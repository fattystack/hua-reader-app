import XCTest
@testable import ReaderCore

final class UpdateFeedTests: XCTestCase {
    private struct Item { var name: String; var date: Date }
    private let calendar = Calendar(identifier: .gregorian)

    func testFreshDropsStoredAndRepeatedKeys() {
        XCTAssertEqual(UpdateFeed.fresh(["a", "b", "a", "c"], existing: ["b"]), ["a", "c"])
    }

    func testExpiredKeepsTheNewest() {
        let items = (0..<5).map { Item(name: "\($0)", date: Date(timeIntervalSince1970: Double($0))) }
        XCTAssertEqual(UpdateFeed.expired(items, date: \.date, cap: 3).map(\.name).sorted(), ["0", "1"])
        XCTAssertTrue(UpdateFeed.expired(items, date: \.date).isEmpty)
    }

    func testGroupByDayIsNewestFirst() {
        let day = calendar.date(from: DateComponents(year: 2026, month: 10, day: 20, hour: 9))!
        let items = [
            Item(name: "old", date: day.addingTimeInterval(-86400)),
            Item(name: "morning", date: day),
            Item(name: "evening", date: day.addingTimeInterval(3600)),
        ]
        let groups = UpdateFeed.groupByDay(items, date: \.date, calendar: calendar)
        XCTAssertEqual(groups.map { $0.items.map(\.name) }, [["evening", "morning"], ["old"]])
    }

    func testCaptionGivesTheAgeOfTheLastCheck() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func caption(_ seconds: TimeInterval) -> String? {
            UpdateFeed.caption(checkedAt: now.addingTimeInterval(-seconds), new: 0, now: now)
        }
        XCTAssertEqual(caption(30), "Checked just now")
        XCTAssertEqual(caption(12 * 60), "Checked 12 min ago")
        XCTAssertEqual(caption(3 * 3600), "Checked 3 hr ago")
        XCTAssertEqual(caption(26 * 3600), "Checked 1 day ago")
        XCTAssertEqual(caption(72 * 3600), "Checked 3 days ago")
    }

    func testCaptionAddsTheNewCount() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(UpdateFeed.caption(checkedAt: now.addingTimeInterval(-300), new: 6, now: now), "Checked 5 min ago · 6 new")
        XCTAssertEqual(UpdateFeed.caption(checkedAt: nil, new: 6, now: now), "6 new")
        XCTAssertNil(UpdateFeed.caption(checkedAt: nil, new: 0, now: now))
    }

    func testHistoryLineShortensTheChapter() {
        XCTAssertEqual(
            UpdateFeed.historyLine(chapter: "Chapter 112", page: "Page 14 of 22", time: "9:41 PM"),
            "Ch. 112 · Page 14 of 22 · 9:41 PM"
        )
        XCTAssertEqual(UpdateFeed.historyLine(chapter: "Volume 3", page: "Finished", time: nil), "Volume 3 · Finished")
        XCTAssertEqual(UpdateFeed.historyLine(chapter: nil, page: "Page 2", time: "9:41 PM"), "Page 2 · 9:41 PM")
    }
}
