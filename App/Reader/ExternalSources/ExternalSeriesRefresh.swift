import Foundation
import Observation
import ReaderCore
import SwiftData

/// Asks a source for a series and keeps its saved page current. The series page and the Updates check both come
/// through here, and the adapter makes a second request for the same series wait for the one already running.
enum ExternalSeriesRefresh {
    /// What the source answered, and whether that differs from the saved copy.
    struct Answer: Sendable {
        let update: ExternalUpdate
        let changed: Bool
    }

    /// `known` are the chapters saved so far, sent along because a source may use them to fetch only what is new.
    /// Stand-ins for downloaded chapters are not the source's, so they stay behind. With `keepsListOverEmpty`, an
    /// answer with no chapters isn't saved over a list that has some: nobody is looking when the Updates check runs.
    static func run(
        pkg: String, source: Int, series: ExternalSeries, known: [ExternalChapter], keepsListOverEmpty: Bool = false
    ) async throws -> Answer {
        let adapter = await ExternalSources.adapter(pkg)
        let sent = known.filter { !$0.url.hasPrefix("local:") }
        let answered = try await adapter.update(source: source, series: series, chapters: sent)
        let result = ExternalUpdate(manga: series.updated(with: answered.manga), chapters: answered.chapters)
        if keepsListOverEmpty, result.chapters.isEmpty, !sent.isEmpty { return Answer(update: result, changed: false) }
        let url = series.url
        let changed = await Task.detached(priority: .utility) {
            ExternalOfflineCache.saveIfChanged(result, pkg: pkg, source: source, seriesURL: url)
        }.value
        return Answer(update: result, changed: changed)
    }

    /// A pull on Updates skips series checked this recently, so pulling again doesn't ask every site again.
    static let updatesMinimumAge: TimeInterval = 10 * 60

    struct Target: Sendable {
        let pkg: String
        let source: Int
        let series: ExternalSeries
    }

    /// A refresh is running: another pull doesn't start a second one over it.
    @MainActor private static var running = false

    /// Every Library series from an installed extension: what `refreshLibrary` asks.
    @MainActor
    static func libraryTargets(in context: ModelContext) -> [Target] {
        let installed = Set(((try? context.fetch(FetchDescriptor<InstalledExtensionRecord>())) ?? []).map(\.pkg))
        let saved = (try? context.fetch(FetchDescriptor<SavedSeries>(predicate: #Predicate { $0.inLibrary && $0.externalPkg != nil }))) ?? []
        return saved.compactMap { entry -> Target? in
            guard let route = entry.externalRoute, installed.contains(route.pkg) else { return nil }
            return Target(pkg: route.pkg, source: route.source, series: route.series)
        }
    }

    /// Part of the Updates check: every Library series from an installed extension, three at a time and one at a time
    /// per package (a package is one site, and its engine runs one call at a time anyway). A changed answer updates the
    /// Library entry, so its chapter count and the memo the source wants back stay current.
    @MainActor
    static func refreshLibrary(container: ModelContainer) async {
        await refreshLibrary(container: container, targets: libraryTargets(in: container.mainContext), progress: nil)
    }

    /// `targets` from `libraryTargets`, counted by the Library refresh beforehand; `progress` is told as each answers
    /// (all at once when another refresh of them is already running).
    @MainActor
    static func refreshLibrary(container: ModelContainer, targets: [Target], progress: LibraryRefreshProgress?) async {
        guard !targets.isEmpty else { return }
        guard !running else {
            progress?.advance(by: targets.count)
            return
        }
        running = true
        defer { running = false }
        // Nobody waits on these calls, so they give way to the reader's (`waitUntilIdle`).
        await ExternalSources.$inBackground.withValue(true) {
            await HostThrottle.run(targets, total: 3, perHost: 1, host: { $0.pkg }) { target in
                await refresh(target, container: container)
                await progress?.advance()
            }
        }
    }

    private static func refresh(_ target: Target, container: ModelContainer) async {
        // While someone browses or reads this source, its series wait: each refresh call held the source's one main
        // lane and spent its rate limit, so every list, series page and chapter opened then took a second or two longer.
        // Before the age check, so a series the reader just opened isn't asked for again.
        await ExternalSources.adapter(target.pkg).waitUntilIdle()
        let url = target.series.url
        let stamp = ExternalOfflineCache.stamp(pkg: target.pkg, source: target.source, seriesURL: url)
        guard CacheFreshness.needsRefresh(fetchedAt: stamp?.fetchedAt, maxAge: updatesMinimumAge) else { return }
        let known = ExternalOfflineCache.update(pkg: target.pkg, source: target.source, seriesURL: url)?.chapters ?? []
        guard let answer = try? await run(
            pkg: target.pkg, source: target.source, series: target.series, known: known, keepsListOverEmpty: true
        ) else { return }
        // An empty answer over a saved list was kept out of the saved copy, so it stays out of the Library entry too.
        guard answer.changed || !answer.update.chapters.isEmpty else { return }
        await MainActor.run {
            let context = container.mainContext
            guard let entry = SavedSeries.findExternal(context, pkg: target.pkg, source: target.source, url: url) else { return }
            // Also when the saved copy already held this answer: the series page may have saved it while the entry was
            // left behind (added from Browse with no chapter count, say). A no-op when the entry already matches.
            entry.refreshExternal(answer.update.manga, chapterCount: answer.update.chapters.count, refreshed: true)
            if context.hasChanges { try? context.save() }
            if answer.changed {
                ExternalSeriesRefreshed.shared.note(SavedSeries.externalKey(pkg: target.pkg, source: target.source, url: url))
            }
        }
    }
}

/// Library series whose saved page a refresh just changed, so a series page that is open shows the new chapters
/// rather than the list it loaded.
@MainActor
@Observable
final class ExternalSeriesRefreshed {
    static let shared = ExternalSeriesRefreshed()

    private var versions: [String: Int] = [:]

    /// Moves on each time the saved page of the series with this `SavedSeries.externalKey` changes.
    func version(of key: String) -> Int { versions[key, default: 0] }

    func note(_ key: String) { versions[key, default: 0] += 1 }
}

extension ExternalSeries {
    /// A source's answer for this series laid over what was known of it, as Mihon does: the address stays the one it
    /// was asked with (a series' details often don't carry one, and the Library entry, its saved page and its
    /// downloads are all found by it), and a detail the answer leaves blank keeps the known one, so a source whose
    /// details page has no title or cover doesn't blank them in the Library.
    func updated(with answer: ExternalSeries) -> ExternalSeries {
        func kept(_ new: String, _ old: String) -> String {
            new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? old : new
        }
        var merged = answer
        merged.url = url
        merged.title = kept(answer.title, title)
        merged.author = kept(answer.author, author)
        merged.artist = kept(answer.artist, artist)
        merged.description = kept(answer.description, description)
        merged.genre = kept(answer.genre, genre)
        merged.thumbnail_url = kept(answer.thumbnail_url, thumbnail_url)
        // 0 is "unknown".
        if answer.status == 0 { merged.status = status }
        return merged
    }
}
