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

    private func controller(_ service: TrackingService = .aniList) -> TrackingController {
        let defaults = UserDefaults(suiteName: "tracking-queue-tests")!
        defaults.removePersistentDomain(forName: "tracking-queue-tests")
        let controller = TrackingController(service, defaults: defaults)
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
        let second = TrackingController(.aniList, defaults: UserDefaults(suiteName: "tracking-queue-tests")!)
        XCTAssertEqual(second.pending, ["Series": 3])
    }

    func testServicesKeepSeparateLinksAndQueues() async {
        let defaults = UserDefaults(suiteName: "tracking-queue-tests")!
        defaults.removePersistentDomain(forName: "tracking-queue-tests")
        let trackers = Trackers(defaults: defaults)
        trackers.mal.setLink(series: "Series", entry: TrackerEntry(id: 9, title: "Series"))
        XCTAssertNil(trackers.aniList.link(series: "Series"))
        XCTAssertTrue(trackers.isLinked(series: "Series"))

        let tracker = FakeTracker()
        tracker.fail = URLError(.timedOut)
        await trackers.mal.recordFinished(title: "Series c004", series: "Series", using: tracker)
        XCTAssertEqual(trackers.mal.pending, ["Series": 4])
        XCTAssertTrue(trackers.aniList.pending.isEmpty)

        let relaunched = Trackers(defaults: defaults)
        XCTAssertEqual(relaunched.mal.link(series: "Series")?.id, 9)
        XCTAssertEqual(relaunched.mal.pending, ["Series": 4])
        XCTAssertNil(relaunched.aniList.link(series: "Series"))
        XCTAssertNotNil(defaults.data(forKey: "mal.links"))
        XCTAssertNil(defaults.data(forKey: "anilist.links"))
    }

    func testLinksFollowANewTitle() {
        let defaults = UserDefaults(suiteName: "tracking-queue-tests")!
        defaults.removePersistentDomain(forName: "tracking-queue-tests")
        let trackers = Trackers(defaults: defaults)
        trackers.aniList.setLink(series: "Old Name", entry: TrackerEntry(id: 3, title: "Series"))
        trackers.mal.setLink(series: "Old Name", entry: TrackerEntry(id: 5, title: "Series"))
        trackers.mal.setLink(series: "New Name", entry: TrackerEntry(id: 6, title: "Mine"))

        trackers.copyLinks(from: "Old Name", to: "New Name")
        XCTAssertEqual(trackers.aniList.link(series: "New Name")?.id, 3)
        XCTAssertEqual(trackers.aniList.link(series: "Old Name")?.id, 3, "another series can go by the old title")
        XCTAssertEqual(trackers.mal.link(series: "New Name")?.id, 6, "a link under the new title is kept")
        XCTAssertFalse(trackers.aniList.copyLink(from: "Old Name", to: ""))
        XCTAssertFalse(trackers.aniList.copyLink(from: "Missing", to: "Elsewhere"))
    }

    func testOnlyARefusedRefreshSignsOut() {
        XCTAssertEqual(TrackingController.refreshFailure(status: 400), .rejected, "invalid_grant")
        XCTAssertEqual(TrackingController.refreshFailure(status: 401), .rejected)
        XCTAssertEqual(TrackingController.refreshFailure(status: 429), .unreachable, "rate limited, not refused")
        XCTAssertEqual(TrackingController.refreshFailure(status: 503), .unreachable)
        XCTAssertEqual(TrackingController.refreshFailure(status: 200), .unreachable, "a page that isn't MAL's answer")
    }
}
