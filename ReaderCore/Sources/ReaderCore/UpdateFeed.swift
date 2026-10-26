import Foundation

/// Pure rules for the Updates list: dedupe, cap and group by day.
public enum UpdateFeed {
    public static let cap = 200

    public struct DayGroup<Item> {
        public var day: Date
        public var items: [Item]
    }

    /// Keys not already stored, each once, in the given order.
    public static func fresh(_ keys: [String], existing: Set<String>) -> [String] {
        var seen = existing
        return keys.filter { seen.insert($0).inserted }
    }

    /// The items to delete so only the newest `cap` remain.
    public static func expired<Item>(_ items: [Item], date: KeyPath<Item, Date>, cap: Int = cap) -> [Item] {
        Array(items.sorted { $0[keyPath: date] > $1[keyPath: date] }.dropFirst(cap))
    }

    /// Newest day first, newest item first within a day.
    public static func groupByDay<Item>(
        _ items: [Item], date: KeyPath<Item, Date>, calendar: Calendar = .current
    ) -> [DayGroup<Item>] {
        let sorted = items.sorted { $0[keyPath: date] > $1[keyPath: date] }
        return Dictionary(grouping: sorted) { calendar.startOfDay(for: $0[keyPath: date]) }
            .map { DayGroup(day: $0.key, items: $0.value) }
            .sorted { $0.day > $1.day }
    }
}

public extension WatchedChapter {
    /// Unique per server, series and chapter, so a chapter is listed once.
    var key: String { "\(series)/\(id)" }
}
