import Foundation

/// Per-comic bookmarked page indexes, kept sorted and unique.
public enum Bookmarks {
    public static func toggled(_ pages: [Int], page: Int) -> [Int] {
        pages.contains(page) ? pages.filter { $0 != page } : (pages + [page]).sorted()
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
