import Foundation

/// Per-comic bookmarked page indexes, kept sorted and unique.
public enum Bookmarks {
    public static func toggled(_ pages: [Int], page: Int) -> [Int] {
        pages.contains(page) ? pages.filter { $0 != page } : (pages + [page]).sorted()
    }
}

/// Bookmark taps the reader has not written to the chapter's record yet. Only the reader shows bookmarks, so it keeps
/// a burst of taps here and writes the result once, instead of saving on every tap.
public struct PendingBookmarks: Equatable, Sendable {
    /// The chapter the taps were on. Written to that chapter even after the reader has moved to another.
    public let chapterID: UUID
    public let pages: [Int]

    public init(chapterID: UUID, pages: [Int]) {
        self.chapterID = chapterID
        self.pages = pages
    }

    /// What the reader shows for `chapterID`: the taps not yet written when they are that chapter's, else `saved`.
    public static func shown(_ pending: PendingBookmarks?, chapterID: UUID, saved: [Int]) -> [Int] {
        guard let pending, pending.chapterID == chapterID else { return saved }
        return pending.pages
    }

    /// Toggles `page` on top of what is shown for `chapterID`.
    public static func toggled(_ pending: PendingBookmarks?, chapterID: UUID, saved: [Int], page: Int) -> PendingBookmarks {
        PendingBookmarks(chapterID: chapterID, pages: Bookmarks.toggled(shown(pending, chapterID: chapterID, saved: saved), page: page))
    }

    /// The list to write over `saved`, or nil when the taps cancelled out and there is nothing to save.
    public func write(over saved: [Int]) -> [Int]? {
        pages == saved ? nil : pages
    }
}

/// The chapter/volume line shown under the title in the reader.
public enum ChapterSubtitle {
    /// A downloaded book (series known) reads "Series / book title"; otherwise "Vol. 3" / "Ch. 12" tokens are parsed from the title.
    public static func make(title: String, seriesName: String?) -> (title: String, subtitle: String?) {
        if let series = seriesName, !series.isEmpty, series != title { return (series, title) }
        return (title, parse(title))
    }

    /// "Vol. 3 Ch. 12", "Volume 2", "ch12" become "Vol. 3 · Ch. 12", "Vol. 2", "Ch. 12"; nil when no token is found.
    public static func parse(_ text: String) -> String? {
        let pattern = #"(?<![A-Za-z])(vol(?:ume)?|ch(?:apter)?)\.?\s*(\d+(?:\.\d+)?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let ns = text as NSString
        let parts = regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            let kind = ns.substring(with: match.range(at: 1)).lowercased().hasPrefix("v") ? "Vol." : "Ch."
            return "\(kind) \(ns.substring(with: match.range(at: 2)))"
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
