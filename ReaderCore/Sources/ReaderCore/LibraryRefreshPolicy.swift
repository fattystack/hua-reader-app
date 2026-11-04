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
}
