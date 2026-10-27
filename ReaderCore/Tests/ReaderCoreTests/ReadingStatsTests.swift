import XCTest
@testable import ReaderCore

final class ReadingStatsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 10_000_000)

    private func comic(_ title: String, pages: Int = 10, last: Int = 0, daysAgo: Double?) -> ReadingStats.Comic {
        .init(title: title, pageCount: pages, lastPage: last,
              lastReadAt: daysAgo.map { now.addingTimeInterval(-$0 * 86_400) })
    }

    func testCountsAndWindows() {
        let stats = ReadingStats([
            comic("unread", daysAgo: nil),
            comic("mid", last: 3, daysAgo: 1),
            comic("done", last: 9, daysAgo: 10),
            comic("old", last: 0, daysAgo: 40),
        ], now: now)
        XCTAssertEqual(stats.total, 4)
        XCTAssertEqual(stats.started, 3)
        XCTAssertEqual(stats.finished, 1)
        XCTAssertEqual(stats.inProgress, 2)
        XCTAssertEqual(stats.pagesRead, 4 + 10 + 1)
        XCTAssertEqual(stats.readLast7Days, 1)
        XCTAssertEqual(stats.readLast30Days, 2)
        XCTAssertEqual(stats.recent.map(\.title), ["mid", "done", "old"])
    }

    func testRecentCapsAtFiveAndEmpty() {
        let many = (0..<7).map { comic("c\($0)", daysAgo: Double($0)) }
        XCTAssertEqual(ReadingStats(many, now: now).recent.map(\.title), ["c0", "c1", "c2", "c3", "c4"])
        XCTAssertTrue(ReadingStats([comic("x", daysAgo: nil)], now: now).isEmpty)
    }
}
