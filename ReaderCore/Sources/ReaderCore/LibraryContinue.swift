import Foundation

/// One thing the Library's Continue reading card could show: a local comic or a saved series.
public struct ContinueCandidate: Equatable, Sendable, Identifiable {
    public var id: String
    public var lastReadAt: Date?
    /// True once the last page (or last chapter) was reached; a finished item never shows on the card.
    public var finished: Bool
    /// When History hid the item. A later read brings it back, as it does in History.
    public var hiddenAt: Date?

    public init(id: String, lastReadAt: Date?, finished: Bool, hiddenAt: Date? = nil) {
        self.id = id
        self.lastReadAt = lastReadAt
        self.finished = finished
        self.hiddenAt = hiddenAt
    }
}

/// The rule behind the Library's Continue reading card (UX 16).
public enum LibraryContinue {
    /// The most recently read item that is still in progress, or nil when nothing is. Ties fall back to the id so the pick is stable.
    public static func pick(_ candidates: [ContinueCandidate]) -> ContinueCandidate? {
        candidates
            .filter { candidate in
                guard let read = candidate.lastReadAt, !candidate.finished else { return false }
                return read > (candidate.hiddenAt ?? .distantPast)
            }
            .sorted { lhs, rhs in
                let left = lhs.lastReadAt ?? .distantPast
                let right = rhs.lastReadAt ?? .distantPast
                if left != right { return left > right }
                return lhs.id < rhs.id
            }
            .first
    }

    /// "8 pages left", "1 page left"; nil when the count is unknown or nothing is left.
    public static func pagesLeftText(_ pagesLeft: Int) -> String? {
        guard pagesLeft > 0 else { return nil }
        return "\(pagesLeft) \(pagesLeft == 1 ? "page" : "pages") left"
    }
}

public extension UpdateFeed {
    /// Whether the Library badge shows: an update was found after the user last opened New chapters.
    static func hasUnseen(newestFoundAt: Date?, seenAt: Date?) -> Bool {
        guard let newestFoundAt else { return false }
        return newestFoundAt > (seenAt ?? .distantPast)
    }

    /// "Checked 12 min ago · 6 new": the caption under the segmented control. Nil before the first check.
    static func caption(checkedAt: Date?, now: Date = .now, unread: Int) -> String? {
        guard let checkedAt else { return nil }
        // The caption is English copy; en_CA would make the units "mins".
        let ago = RelativeDateTimeFormatter()
        ago.locale = Locale(identifier: "en_US")
        ago.unitsStyle = .short
        ago.dateTimeStyle = .named
        var text = now.timeIntervalSince(checkedAt) < 60
            ? "Checked just now"
            : "Checked " + ago.localizedString(for: checkedAt, relativeTo: now).replacing(".", with: "")
        if unread > 0 { text += " · \(unread) new" }
        return text
    }
}
