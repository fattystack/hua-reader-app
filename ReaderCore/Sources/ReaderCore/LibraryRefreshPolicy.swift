import Foundation

/// The Library's pull to refresh, and the same refresh run by itself while the app is open, without the network: when
/// it runs, and what one server's answer about a Library series changes.
public enum LibraryRefreshPolicy {
    /// How old the last refresh has to be before opening the app, or staying in it, starts another.
    public static let interval: TimeInterval = 15 * 60

    /// What asking a server for one Library series found.
    public enum Answer: Equatable, Sendable {
        /// The server lists the series, with this many chapters.
        case chapters(Int)
        /// The server said the series is not there (404 or 410).
        case missing
        /// No usable answer: offline, signed out, a server error, a list that stopped part way.
        case failed
    }

    /// What the refresh does to the Library entry.
    public enum Change: Equatable, Sendable {
        case none
        case chapterCount(Int)
        /// The series left the server, so it leaves the Library (its reading history stays).
        case remove
    }

    /// `chapterCount` is the entry's count now. `serverAnswered`: the server's own root answered in this refresh, so a
    /// missing series is really gone, not a wrong address or a proxy answering 404 for everything. Without that,
    /// nothing is removed. An answer of no chapters keeps the count: a server part way through a scan can list none.
    public static func change(for answer: Answer, chapterCount: Int, serverAnswered: Bool) -> Change {
        switch answer {
        case .chapters(let count):
            return count > 0 && count != chapterCount ? .chapterCount(count) : .none
        case .missing:
            return serverAnswered ? .remove : .none
        case .failed:
            return .none
        }
    }

    /// An HTTP error status as an answer: only "not found" and "gone" say the series is missing.
    public static func answer(forStatus code: Int) -> Answer {
        code == 404 || code == 410 ? .missing : .failed
    }

    /// Whether opening the app, or the timer while it stays open, refreshes now: switched on, and the last refresh is
    /// `interval` old (or never ran, or the clock moved back past it).
    public static func isDue(enabled: Bool, lastRefresh: Date?, now: Date = .now) -> Bool {
        enabled && CacheFreshness.needsRefresh(fetchedAt: lastRefresh, now: now, maxAge: interval)
    }

    // MARK: Pull

    /// How far past the top the Library is pulled before letting go refreshes.
    public static let pullThreshold: Double = 80

    /// How full the pull ring is for `distance` points pulled past the top: 0 at rest, 1 once letting go refreshes.
    public static func pullProgress(_ distance: Double) -> Double {
        guard distance.isFinite, distance > 0 else { return 0 }
        return min(distance / pullThreshold, 1)
    }

    /// The pill under the bar once a pull's refresh is done. `newChapters` is what the Updates check found on Komga,
    /// Kavita and OPDS servers (extension series and plugin novels keep their counts on the Library entry, not in
    /// Updates); nil when it didn't run. `offline`: Downloaded only is on, so nothing was asked of a server.
    public static func doneLine(newChapters: Int?, offline: Bool) -> String {
        if offline { return "Downloaded only is on" }
        switch newChapters ?? 0 {
        case ...0: return "Library refreshed"
        case 1: return "1 new chapter"
        case let count: return "\(count) new chapters"
        }
    }

    /// The pill while series are being asked: the one in hand out of every series the refresh will ask, so the first
    /// reads "1 of 12" and the last "12 of 12".
    public static func progressLine(_ count: LibraryRefreshCount) -> String {
        "Updating \(count.current) of \(count.total) series"
    }
}

/// How far a Library refresh is through its series: Komga, Kavita and OPDS series, extension series and plugin novels.
public struct LibraryRefreshCount: Equatable, Sendable {
    public private(set) var total: Int
    public private(set) var done: Int

    public init(total: Int = 0, done: Int = 0) {
        self.total = max(0, total)
        self.done = min(max(0, done), self.total)
    }

    /// One more series answered (or `count`, for a part skipped all at once). Never past `total`.
    public mutating func advance(by count: Int = 1) {
        done = min(total, done + max(0, count))
    }

    /// The series being asked now, counted from 1: one past those done, and `total` once they all are.
    public var current: Int { min(total, done + 1) }

    /// How full the pill's ring is.
    public var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }
}

