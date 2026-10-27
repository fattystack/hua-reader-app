@testable import Reader
import ReaderCore
import XCTest

@MainActor
final class TrackingQueueTests: XCTestCase {
    /// Fails every call while `fail` is set, then records the chapters it was given.
    final class FakeTracker: Tracker, @unchecked Sendable {
        var fail: Error?
        var updates: [Int] = []
        func search(_ title: String) async throws -> [TrackerEntry] { [] }
        func entry(id: Int) async throws -> TrackerEntry? {
            if let fail { throw fail }
            return TrackerEntry(id: id, title: "Series")
        }
        func update(id: Int, chaptersRead: Int, status: TrackerStatus, score: Double?) async throws -> TrackerEntry {
            updates.append(chaptersRead)
            return TrackerEntry(id: id, title: "Series", status: status, progress: chaptersRead)
        }
    }

    private func controller() -> TrackingController {
        let defaults = UserDefaults(suiteName: "tracking-queue-tests")!
        defaults.removePersistentDomain(forName: "tracking-queue-tests")
        let controller = TrackingController(defaults: defaults)
        controller.setLink(series: "Series", entry: TrackerEntry(id: 7, title: "Series"))
        return controller
    }

    func testFailedPushIsQueuedAtHighestChapterAndRetried() async {
        let controller = controller()
        let tracker = FakeTracker()
        tracker.fail = URLError(.notConnectedToInternet)
        await controller.recordFinished(title: "Series c003", series: "Series", using: tracker)
        await controller.recordFinished(title: "Series c005", series: "Series", using: tracker)
        await controller.recordFinished(title: "Series c004", series: "Series", using: tracker)
        XCTAssertEqual(controller.pending, ["Series": 5])

        tracker.fail = nil
        await controller.retryPending(using: tracker)
        XCTAssertEqual(tracker.updates, [5])
        XCTAssertTrue(controller.pending.isEmpty)
    }

    func testUnauthorizedKeepsQueue() async {
        let controller = controller()
        let tracker = FakeTracker()
        tracker.fail = TrackerError.unauthorized
        await controller.recordFinished(title: "Series c003", series: "Series", using: tracker)
        XCTAssertEqual(controller.pending, ["Series": 3])
    }

    func testQueueSurvivesRelaunch() async {
        let first = controller()
        let tracker = FakeTracker()
        tracker.fail = URLError(.timedOut)
        await first.recordFinished(title: "Series c003", series: "Series", using: tracker)
        let second = TrackingController(defaults: UserDefaults(suiteName: "tracking-queue-tests")!)
        XCTAssertEqual(second.pending, ["Series": 3])
    }
}
