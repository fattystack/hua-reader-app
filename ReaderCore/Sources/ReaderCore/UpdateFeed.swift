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

    /// "Checked 12 min ago · 6 new". Nil when nothing was ever checked and nothing is new.
    public static func caption(checkedAt: Date?, new: Int, now: Date = .now) -> String? {
        let parts = [checkedAt.map { "Checked " + age(now.timeIntervalSince($0)) }, new > 0 ? "\(new) new" : nil]
        let text = parts.compactMap { $0 }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }

    private static func age(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        if minutes < 24 * 60 { return "\(minutes / 60) hr ago" }
        let days = minutes / (24 * 60)
        return "\(days) \(days == 1 ? "day" : "days") ago"
    }

    /// "Ch. 112 · Page 14 of 22 · 9:41 PM", shortened so the page and time fit on one line.
    public static func historyLine(chapter: String?, page: String, time: String?) -> String {
        let short = chapter.map { $0.hasPrefix("Chapter ") ? "Ch. " + $0.dropFirst("Chapter ".count) : $0 }
        return [short, page, time].compactMap { $0 }.joined(separator: " · ")
    }
}

public extension WatchedChapter {
    /// Unique per server, series and chapter, so a chapter is listed once.
    var key: String { "\(series)/\(id)" }
}
