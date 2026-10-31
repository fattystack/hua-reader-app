#if DEBUG
import Foundation
import ReaderCore
import SwiftData

/// `-UITestChapterAlerts`: runs the refresh twice against the fixture servers and returns a one-line report.
/// Posting is skipped, so notification delivery itself is not covered.
enum ChapterAlertsDebug {
    @MainActor
    static func runIfRequested(container: ModelContainer) async -> String? {
        guard ProcessInfo.processInfo.arguments.contains("-UITestChapterAlerts") else { return nil }
        UserDefaults.standard.removeObject(forKey: "chapterWatch")
        let first = await ChapterAlerts.refresh(container: container, notify: false)
        let second = await ChapterAlerts.refresh(container: container, notify: false)
        return "tracked=\(first.tracked) new1=\(first.new.count) new2=\(second.new.count)"
    }

    /// `-UITestSeedUpdates`: six chapters over three days on the fixture servers, the first streamable, checked 5 minutes ago.
    @MainActor
    static func seedUpdatesIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.arguments.contains("-UITestSeedUpdates") else { return }
        let context = container.mainContext
        try? context.delete(model: UpdateRecord.self)
        let servers = (try? context.fetch(FetchDescriptor<ServerRecord>())) ?? []
        let server = servers.first { $0.kind == .opds }
        let komga = servers.first { $0.kind == .komga }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let rows: [(String, String, String, Int)] = [
            ("Fixture Series", "Fixture Chapter One", "One", 0), ("Fixture Series", "Fixture Chapter Two", "Two", 0),
            ("Another Series", "Chapter 12", "Three", -1), ("Older Series", "Chapter 3", "One", -3),
            ("Older Series", "Chapter 2", "Two", -3),
        ]
        for (index, row) in rows.enumerated() {
            let chapter = WatchedChapter(
                id: row.2, series: "seed/\(row.0)", seriesTitle: row.0, title: row.1, serverID: server?.id,
                thumbnail: URL(string: "https://opds.test/t/\(row.2).jpg"), link: URL(string: "https://opds.test/all.xml")
            )
            let day = calendar.date(byAdding: .day, value: row.3, to: today)!
            context.insert(UpdateRecord(chapter, serverName: server?.name ?? "", foundAt: day.addingTimeInterval(Double(60 - index))))
        }
        let book = WatchedChapter(
            id: "v1", series: "seed/komga", seriesTitle: "Fixture Series", title: "Fixture Volume 1", serverID: komga?.id,
            thumbnail: URL(string: "https://komga.test/api/v1/books/v1/thumbnail"), link: nil
        )
        context.insert(UpdateRecord(book, serverName: komga?.name ?? "", foundAt: today.addingTimeInterval(120)))
        try? context.save()
        UserDefaults.standard.set(Date.now.timeIntervalSince1970 - 300, forKey: ChapterAlerts.checkedAtKey)
        UserDefaults.standard.removeObject(forKey: ChapterAlerts.seenAtKey)
    }
}
#endif
