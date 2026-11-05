import Foundation
import ReaderCore
import SwiftData

/// Part of the Updates check for Library novels from plugins. Their pages open from the device (see
/// `NovelPluginNovelView.load`), so this is one of the times their chapter lists are asked again.
enum NovelPluginRefresh {
    struct Target: Sendable {
        let pluginID: String
        let path: String
    }

    /// A refresh is running: another pull doesn't start a second one over it.
    @MainActor private static var running = false

    /// Every Library novel from an installed plugin, with Light novels on: what `refreshLibrary` asks.
    @MainActor
    static func libraryTargets(in context: ModelContext) -> [Target] {
        guard Labs.novelsEnabled() else { return [] }
        let installed = Set(((try? context.fetch(FetchDescriptor<InstalledNovelPluginRecord>())) ?? []).map(\.pluginID))
        let saved = (try? context.fetch(FetchDescriptor<SavedSeries>(predicate: #Predicate { $0.inLibrary && $0.externalPkg != nil }))) ?? []
        return saved.compactMap { entry -> Target? in
            guard let route = entry.novelPluginRoute, installed.contains(route.pluginID) else { return nil }
            return Target(pluginID: route.pluginID, path: route.novel.path)
        }
    }

    /// Every Library novel from an installed plugin: three at a time, and one at a time per plugin (a plugin is one
    /// site). A novel checked in the last ten minutes is skipped, as for extension series.
    @MainActor
    static func refreshLibrary(container: ModelContainer) async {
        await refreshLibrary(container: container, targets: libraryTargets(in: container.mainContext), progress: nil)
    }

    /// `targets` from `libraryTargets`, counted by the Library refresh beforehand; `progress` is told as each answers
    /// (all at once when another refresh of them is already running, or nothing may be asked).
    @MainActor
    static func refreshLibrary(container: ModelContainer, targets: [Target], progress: LibraryRefreshProgress?) async {
        guard !targets.isEmpty else { return }
        guard !Privacy.offlineOnly, Labs.novelsEnabled(), !running else {
            progress?.advance(by: targets.count)
            return
        }
        running = true
        defer { running = false }
        await HostThrottle.run(targets, total: 3, perHost: 1, host: { $0.pluginID }) { target in
            await refresh(target, container: container)
            await progress?.advance()
        }
    }

    private static func refresh(_ target: Target, container: ModelContainer) async {
        let key = NovelChapterStore.novelKey(pluginID: target.pluginID, novelPath: target.path)
        let kept = NovelChapterStore.readSavedDetail(novelKey: key)
        guard CacheFreshness.needsRefresh(fetchedAt: kept?.fetchedAt, maxAge: ExternalSeriesRefresh.updatesMinimumAge),
              let fresh = try? await fetchAll(pluginID: target.pluginID, path: target.path) else { return }
        // Nobody is looking when the Updates check runs: an empty answer isn't saved over a list that has chapters,
        // the one kept with downloads included.
        if fresh.chapters.isEmpty, kept?.detail.chapters.isEmpty == false { return }
        let withDownloads = !NovelChapterStore.files(novelKey: key).isEmpty
        NovelChapterStore.saveFetchedDetail(fresh, novelKey: key, inLibrary: true, withDownloads: withDownloads)
        await MainActor.run {
            let context = container.mainContext
            guard !fresh.chapters.isEmpty,
                  let entry = SavedSeries.findNovelPlugin(context, pluginID: target.pluginID, path: target.path),
                  entry.chapterCount != fresh.chapters.count else { return }
            entry.setRefreshedChapterCount(fresh.chapters.count)
            try? context.save()
        }
    }

    /// The novel's page with every page of its chapter list, for sources that split it.
    static func fetchAll(pluginID: String, path: String) async throws -> NovelPluginDetail {
        let runtime = await NovelPluginRuntime.shared
        let descriptor = try await runtime.descriptor(pluginID)
        var detail = try await runtime.novel(pluginID, path: path)
        guard descriptor.hasParsePage, detail.chapterPages > 1 else { return detail }
        var known = Set(detail.chapters.map(\.path))
        // Page 1 is usually what parseNovel already returned; ask for it only when it gave no chapters.
        for page in (detail.chapters.isEmpty ? 1 : 2)...detail.chapterPages {
            try Task.checkCancellation()
            let more = try await runtime.chapterPage(pluginID, path: path, page: page)
            for chapter in more.chapters where known.insert(chapter.path).inserted { detail.chapters.append(chapter) }
        }
        return detail
    }
}
