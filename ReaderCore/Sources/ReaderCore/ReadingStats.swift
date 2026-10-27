import Foundation

/// Reading totals derived from each comic's saved progress; nothing extra is tracked.
public struct ReadingStats: Equatable, Sendable {
    public struct Comic: Equatable, Sendable {
        public var title: String
        public var pageCount: Int
        public var lastPage: Int
        public var lastReadAt: Date?

        public init(title: String, pageCount: Int, lastPage: Int, lastReadAt: Date?) {
            self.title = title
            self.pageCount = pageCount
            self.lastPage = lastPage
            self.lastReadAt = lastReadAt
        }
    }

    public let total: Int
    public let started: Int
    public let finished: Int
    public var inProgress: Int { started - finished }
    /// Approximation: lastPage + 1 for every started comic, capped at its page count.
    public let pagesRead: Int
    public let readLast7Days: Int
    public let readLast30Days: Int
    /// Up to five titles, newest first.
    public let recent: [Comic]

    public var isEmpty: Bool { started == 0 }

    public init(_ comics: [Comic], now: Date = .now) {
        let read = comics.filter { $0.lastReadAt != nil }
        func within(_ days: Int) -> Int {
            let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
            return read.filter { ($0.lastReadAt ?? .distantPast) >= cutoff }.count
        }
        total = comics.count
        started = read.count
        finished = read.filter { $0.pageCount > 0 && $0.lastPage >= $0.pageCount - 1 }.count
        pagesRead = read.reduce(0) { $0 + min(max($1.lastPage + 1, 0), max($1.pageCount, 0)) }
        readLast7Days = within(7)
        readLast30Days = within(30)
        recent = Array(read.sorted { ($0.lastReadAt ?? .distantPast) > ($1.lastReadAt ?? .distantPast) }.prefix(5))
    }
}
