import BackgroundTasks
import Foundation
import ReaderCore
import SwiftData
import UserNotifications

/// New-chapter alerts (Pro): a background refresh checks the user's servers and posts local notifications.
/// Every series on a saved server counts as followed. Komga: the server's latest books. OPDS: the entries of each
/// first-level sub-catalog, one series per sub-catalog.
enum ChapterAlerts {
    static let taskID = "com.fattystack.mangoreader.chapter-refresh"
    static let enabledKey = "chapterAlertsEnabled"
    private static let watchKey = "chapterWatch"
    static let checkedAtKey = "updatesCheckedAt"
    static let seenAtKey = "updatesSeenAt"

    private struct Target: Sendable {
        var id: UUID
        var kind: ServerKind
        var urlString: String
        var source: ServerSource
    }

    static func register(container: ModelContainer, pro: ProStore) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            nonisolated(unsafe) let task = task
            let work = Task { @MainActor in
                schedule()
                await pro.refresh()
                guard pro.isPro, UserDefaults.standard.bool(forKey: enabledKey) else {
                    task.setTaskCompleted(success: true)
                    return
                }
                _ = await refresh(container: container, notify: true)
                task.setTaskCompleted(success: !Task.isCancelled)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Asks for notification permission (only when the user turns alerts on) and schedules the refresh.
    static func enable() async -> Bool {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        if granted { schedule() }
        return granted
    }

    static func disable() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskID)
    }

    /// Fetches every server, diffs against the saved watch and (optionally) posts a notification per new chapter.
    @MainActor
    static func refresh(container: ModelContainer, notify: Bool) async -> (tracked: Int, new: [WatchedChapter]) {
        guard !Privacy.offlineOnly else { return (0, []) } // downloaded only: no network
        let servers = (try? container.mainContext.fetch(FetchDescriptor<ServerRecord>())) ?? []
        let targets = servers.map { Target(id: $0.id, kind: $0.kind, urlString: $0.urlString, source: $0.source) }
        var fetched: [WatchedChapter] = []
        for target in targets where !Task.isCancelled {
            fetched += (try? await chapters(of: target)) ?? []
        }
        guard !Task.isCancelled else { return (0, []) }
        var watch = savedWatch()
        // The list keeps every new chapter; only the notifications are capped per run.
        let new = watch.update(with: fetched, limit: .max)
        if let data = try? JSONEncoder().encode(watch) { UserDefaults.standard.set(data, forKey: watchKey) }
        record(new, servers: servers, in: container.mainContext)
        UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: checkedAtKey)
        if notify { await post(Array(new.prefix(ChapterWatch.maxAlertsPerRun))) }
        return (Set(fetched.map(\.series)).count, new)
    }

    /// Stores new chapters for the Updates page, skipping ones already listed, and keeps only the newest `UpdateFeed.cap`.
    @MainActor
    private static func record(_ new: [WatchedChapter], servers: [ServerRecord], in context: ModelContext) {
        let names = Dictionary(servers.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let existing = (try? context.fetch(FetchDescriptor<UpdateRecord>())) ?? []
        let keys = Set(UpdateFeed.fresh(new.map(\.key), existing: Set(existing.map(\.key))))
        var added = Set<String>()
        for chapter in new where keys.contains(chapter.key) && added.insert(chapter.key).inserted {
            context.insert(UpdateRecord(chapter, serverName: chapter.serverID.flatMap { names[$0] } ?? ""))
        }
        let all = (try? context.fetch(FetchDescriptor<UpdateRecord>())) ?? []
        for old in UpdateFeed.expired(all, date: \.foundAt) { context.delete(old) }
        try? context.save()
    }

    private static func savedWatch() -> ChapterWatch {
        UserDefaults.standard.data(forKey: watchKey).flatMap { try? JSONDecoder().decode(ChapterWatch.self, from: $0) }
            ?? ChapterWatch()
    }

    private static func chapters(of target: Target) async throws -> [WatchedChapter] {
        guard let base = URL(string: target.urlString) else { return [] }
        let prefix = target.id.uuidString
        switch target.kind {
        case .komga:
            guard let url = KomgaAPI(base: base).latestBooks else { return [] }
            let page = try JSONDecoder().decode(
                KomgaPage<KomgaBook>.self, from: try await ServerClient.data(url, source: target.source)
            )
            return page.content.compactMap { book in
                guard let series = book.seriesId, KomgaAPI.isValidID(series), KomgaAPI.isValidID(book.id) else { return nil }
                // One baseline per server: books/latest is a window, so per-series baselines would swallow a series' first alert.
                return WatchedChapter(
                    id: book.id, series: "\(prefix)/komga", seriesTitle: book.seriesTitle ?? "Komga", title: book.title,
                    serverID: target.id, thumbnail: KomgaAPI(base: base).bookThumbnail(book.id)
                )
            }
        case .opds:
            let root = try await ServerClient.feed(base, source: target.source)
            var found = chapters(in: root, series: "\(prefix)/root", server: target.id, link: base)
            for entry in root.entries.prefix(10) {
                guard let link = entry.navigation, let feed = try? await ServerClient.feed(link, source: target.source) else { continue }
                found += chapters(in: feed, series: "\(prefix)/\(link.absoluteString)", title: entry.title, server: target.id, link: link)
            }
            return found
        case .kavita:
            // shortcut: Kavita servers aren't watched for new chapters yet; add when its OPDS feed URL needs the key here.
            return []
        }
    }

    private static func chapters(
        in feed: OPDSFeed, series: String, title: String? = nil, server: UUID, link: URL
    ) -> [WatchedChapter] {
        feed.entries.filter { !$0.acquisitions.isEmpty }.map {
            WatchedChapter(
                id: $0.id, series: series, seriesTitle: title ?? feed.title, title: $0.title,
                serverID: server, thumbnail: $0.thumbnail, link: link
            )
        }
    }

    private static func post(_ chapters: [WatchedChapter]) async {
        let center = UNUserNotificationCenter.current()
        for chapter in chapters {
            let content = UNMutableNotificationContent()
            content.title = chapter.seriesTitle
            content.body = "New chapter: \(chapter.title)"
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "\(chapter.series)/\(chapter.id)", content: content, trigger: nil))
        }
    }
}
