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
}
