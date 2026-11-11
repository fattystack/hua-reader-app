import Foundation
import Observation
import ReaderCore
import SwiftData

/// How far the Library refresh running now is through its series, for the pill under the Library's bar: every Komga,
/// Kavita and OPDS series, extension series and plugin novel it will ask is counted when it starts, and each one ticks
/// the count as it answers (or is skipped).
@MainActor
@Observable
final class LibraryRefreshProgress {
    static let shared = LibraryRefreshProgress()

    private(set) var isRunning = false
    private(set) var count = LibraryRefreshCount()
    /// The Updates check is running: it asks each server for its recent chapters, not series by series, so once every
    /// counted series has answered the pill says it is checking rather than holding a count that doesn't move.
    private(set) var checkingUpdates = false

    func begin(total: Int) {
        count = LibraryRefreshCount(total: total)
        checkingUpdates = false
        isRunning = true
    }

    func setCheckingUpdates(_ checking: Bool) {
        checkingUpdates = checking
    }

    func advance(by series: Int = 1) {
        count.advance(by: series)
    }

    func end() {
        isRunning = false
        checkingUpdates = false
    }
}

/// The Library's pull to refresh, and the same refresh run by itself while the app is open (`keepFresh`).
/// First what is in the Library: new files in the watched folder are imported, and a server series its server no
/// longer has leaves the Library (`LibraryRefreshPolicy`). Then every Library series is asked for its chapters: each
/// Komga, Kavita and OPDS series' chapter count then the Updates check (new chapters for the Updates page), and beside
/// them extension series and plugin novels. `LibraryRefreshProgress` follows it, series by series.
enum LibraryRefresh {
    /// More > Advanced > Refresh automatically. On unless switched off.
    static let autoKey = "libraryAutoRefresh"
    static let refreshedAtKey = "libraryRefreshedAt"

    /// The refresh running now. A pull, or the timer, while one runs waits for it rather than starting a second.
    @MainActor private static var current: Task<Int?, Never>?

    static var autoEnabled: Bool {
        #if DEBUG
        // UI tests seed servers and Updates; a refresh on launch would change what they expect to find.
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-UITest") }) { return false }
        // The app hosting the unit tests launches without those arguments, on whatever store the last UI test left
        // behind: a refresh there would start network requests and the extension and plugin engines while XCTest is
        // still connecting to it.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return false }
        #endif
        return UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true
    }

    /// `folder` checks the watched folder first. The automatic refresh leaves it out: opening the app checks it already.
    /// Extension series and plugin novels are part of it, so a large Library from one site keeps it running for minutes;
    /// nothing waits on it but the pill, which counts the series as they answer. Cancelling it (the app going to the
    /// background) stops the server series and the Updates check, not those.
    /// Returns how many new chapters the Updates check found on Komga, Kavita and OPDS servers, for the pull's pill;
    /// extension series and plugin novels update their Library entries but aren't in that count. Nil when it didn't
    /// run (the refresh was cancelled).
    @MainActor
    @discardableResult
    static func run(container: ModelContainer, folder: (@MainActor () async -> Void)? = nil) async -> Int? {
        if let folder { await folder() }
        if let current { return await current.value }
        let task = Task { @MainActor in await refreshAll(container: container) }
        current = task
        let found = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        current = nil
        return found
    }

    @MainActor
    private static func refreshAll(container: ModelContainer) async -> Int? {
        let context = container.mainContext
        let servers = serverTargets(in: context)
        let external = ExternalSeriesRefresh.libraryTargets(in: context)
        let novels = NovelPluginRefresh.libraryTargets(in: context)
        let progress = LibraryRefreshProgress.shared
        progress.begin(total: servers.reduce(0) { $0 + $1.series.count } + external.count + novels.count)
        defer { progress.end() }
        // Extension series and plugin novels start now, beside the servers and each other: they ask other sites, on
        // engines of their own, and waiting behind every server (an unreachable one holds its requests until they time
        // out) and then behind each other kept their new chapters back for minutes. Their own task, so the background
        // cancel doesn't stop them part way: cut short every time, a large Library from one site would start from the
        // top each time and never reach its last series.
        let sources = Task { @MainActor in
            async let series: Void = ExternalSeriesRefresh.refreshLibrary(container: container, targets: external, progress: progress)
            async let plugins: Void = NovelPluginRefresh.refreshLibrary(container: container, targets: novels, progress: progress)
            _ = await (series, plugins)
        }
        let found = await refreshServers(servers, container: container, progress: progress)
        // The pill counts these series too, so the refresh waits for them, cancelled or not.
        await sources.value
        return found
    }

    /// The Komga, Kavita and OPDS part: each series' chapter count, then the Updates check. Nil when cancelled.
    @MainActor
    private static func refreshServers(_ servers: [ServerTarget], container: ModelContainer, progress: LibraryRefreshProgress) async -> Int? {
        await refreshServerSeries(servers, container: container, progress: progress)
        guard !Task.isCancelled else { return nil }
        progress.setCheckingUpdates(true)
        let found = await ChapterAlerts.refresh(container: container, notify: false)
        progress.setCheckingUpdates(false)
        guard !Task.isCancelled else { return nil }
        UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: refreshedAtKey)
        return found.new.count
    }

    /// While the app is open: refreshes once the last refresh is `LibraryRefreshPolicy.interval` old, so on opening
    /// the app and every so often after, until the task is cancelled (the app going to the background). Waits while a
    /// reader is open, so the refresh doesn't compete with its pages.
    @MainActor
    static func keepFresh(container: ModelContainer) async {
        while !Task.isCancelled {
            let stamp = UserDefaults.standard.double(forKey: refreshedAtKey)
            let last = stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
            if !ReaderPresence.shared.isOpen, LibraryRefreshPolicy.isDue(enabled: autoEnabled, lastRefresh: last) {
                await run(container: container)
            }
            try? await Task.sleep(for: .seconds(60))
        }
    }

    // MARK: Server series

    private struct SeriesTarget: Sendable {
        /// `SavedSeries.seriesID` as stored.
        let id: String
        /// The catalog feed for OPDS and Kavita, with the Kavita key put back; nil for Komga.
        let feed: URL?
    }

    private struct ServerTarget: Sendable {
        let id: UUID
        let kind: ServerKind
        let source: ServerSource
        let base: URL
        /// The server's own root, asked first: only when it answers is a missing series taken as gone.
        let root: URL?
        let series: [SeriesTarget]
    }

    private struct Found: Sendable {
        let server: UUID
        let series: String
        let answer: LibraryRefreshPolicy.Answer
        let serverAnswered: Bool
    }

    private actor Collected {
        var found: [Found] = []
        func add(_ item: Found) { found.append(item) }
    }

    /// Every Komga, Kavita and OPDS series in the Library, by server.
    @MainActor
    private static func serverTargets(in context: ModelContext) -> [ServerTarget] {
        let saved = (try? context.fetch(FetchDescriptor<SavedSeries>(
            predicate: #Predicate { $0.inLibrary && $0.externalPkg == nil && $0.serverID != nil }
        ))) ?? []
        guard !saved.isEmpty else { return [] }
        let servers = (try? context.fetch(FetchDescriptor<ServerRecord>())) ?? []
        return servers.compactMap { server -> ServerTarget? in
            let mine = saved.filter { $0.serverID == server.id }
            guard !mine.isEmpty, let base = URL(string: server.urlString) else { return nil }
            let series = mine.map { entry in
                SeriesTarget(id: entry.seriesID, feed: server.kind == .komga ? nil : server.resolved(entry.seriesID))
            }
            return ServerTarget(
                id: server.id, kind: server.kind, source: server.source, base: base, root: root(of: server, base: base),
                series: series
            )
        }
    }

    /// Each series asked of its server: servers side by side, three series at a time on each.
    @MainActor
    private static func refreshServerSeries(
        _ targets: [ServerTarget], container: ModelContainer, progress: LibraryRefreshProgress
    ) async {
        guard !targets.isEmpty else { return }
        let collected = Collected()
        await withTaskGroup(of: Void.self) { group in
            for target in targets {
                group.addTask { await check(target, into: collected, progress: progress) }
            }
        }
        guard !Task.isCancelled else { return }
        let found = await collected.found
        apply(found, in: container.mainContext)
    }

    private static func root(of server: ServerRecord, base: URL) -> URL? {
        switch server.kind {
        case .komga: return KomgaAPI(base: base).libraries
        case .opds: return base
        case .kavita: return Keychain.password(for: server.id).map { KavitaAPI(base: base).opds(apiKey: $0) }
        }
    }

    private static func check(_ server: ServerTarget, into collected: Collected, progress: LibraryRefreshProgress) async {
        var answered = false
        if let root = server.root {
            answered = (try? await ServerClient.data(root, source: server.source, cache: .none)) != nil
        }
        guard !Task.isCancelled else { return }
        let serverAnswered = answered
        await HostThrottle.run(server.series, total: 3, perHost: 3, host: { _ in "" }) { series in
            guard !Task.isCancelled else { return }
            let answer = await ask(series, on: server)
            await collected.add(Found(server: server.id, series: series.id, answer: answer, serverAnswered: serverAnswered))
            await progress.advance()
        }
    }

    /// The most pages of one series' feed a refresh reads.
    private static let maxFeedPages = 50

    private static func ask(_ series: SeriesTarget, on server: ServerTarget) async -> LibraryRefreshPolicy.Answer {
        switch server.kind {
        case .komga:
            guard KomgaAPI.isValidID(series.id) else { return .failed }
            do {
                let found: KomgaSeries = try await komgaGet(KomgaAPI(base: server.base).series(id: series.id), source: server.source)
                return .chapters(found.booksCount)
            } catch {
                return answer(for: error)
            }
        case .opds, .kavita:
            guard let feed = series.feed else { return .failed }
            // Every entry on every page of the series' feed, as the series page counts its chapters. A list that stops
            // part way (an error on a later page, or more than `maxFeedPages`) says nothing: a short count would read
            // as chapters taken away.
            var count = 0
            var seen = Set<URL>()
            var next: URL? = feed
            while let url = next, seen.insert(url).inserted {
                guard seen.count <= maxFeedPages, !Task.isCancelled else { return .failed }
                do {
                    let page = try await ServerClient.feed(url, source: server.source)
                    count += page.entries.count
                    next = page.next
                } catch {
                    return seen.count == 1 ? answer(for: error) : .failed
                }
            }
            return .chapters(count)
        }
    }

    private static func answer(for error: Error) -> LibraryRefreshPolicy.Answer {
        guard let error = error as? ServerError, case .http(let code) = error else { return .failed }
        return LibraryRefreshPolicy.answer(forStatus: code)
    }

    @MainActor
    private static func apply(_ found: [Found], in context: ModelContext) {
        guard !found.isEmpty else { return }
        let saved = (try? context.fetch(FetchDescriptor<SavedSeries>(
            predicate: #Predicate { $0.inLibrary && $0.externalPkg == nil && $0.serverID != nil }
        ))) ?? []
        var entries: [String: SavedSeries] = [:]
        for entry in saved {
            guard let server = entry.serverID else { continue }
            let key = "\(server.uuidString)/\(entry.seriesID)"
            if entries[key] == nil { entries[key] = entry }
        }
        var changed = false
        for item in found {
            guard let entry = entries["\(item.server.uuidString)/\(item.series)"] else { continue }
            switch LibraryRefreshPolicy.change(for: item.answer, chapterCount: entry.chapterCount, serverAnswered: item.serverAnswered) {
            case .none:
                continue
            case .chapterCount(let count):
                entry.setRefreshedChapterCount(count)
            case .remove:
                // Reading history stays: a series that was read only leaves the Library.
                entry.removeFromLibrary(context)
            }
            changed = true
        }
        if changed { try? context.save() }
    }
}
