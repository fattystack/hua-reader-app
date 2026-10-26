#if DEBUG
import Foundation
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
}
#endif
