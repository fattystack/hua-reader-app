import Foundation

/// The Library search, without comparing every title again with `localizedCaseInsensitiveContains` on each keystroke.
/// Each series' titles are folded once (case only, with composed characters joined) into one run of bytes and kept, and
/// a query is a byte search in it. For plain ASCII on both sides that is the same comparison. Anything else that
/// matches is confirmed with `localizedCaseInsensitiveContains`, so a result is never wider than before: combining
/// marks and other scripts follow its rules, and the byte search only skips titles that can't match.
public enum TitleSearch {
    /// A folded query, made once per search rather than once per series.
    public struct Query: Sendable {
        public let text: String
        let bytes: [UInt8]
        let ascii: Bool

        public init(_ text: String) {
            self.text = text
            bytes = TitleSearch.fold(text)
            ascii = bytes.allSatisfy { $0 < 0x80 }
        }
    }

    /// A series' folded titles, joined.
    struct Key: Sendable {
        let bytes: [UInt8]
        let ascii: Bool

        init(_ text: String) {
            bytes = TitleSearch.fold(text)
            ascii = bytes.allSatisfy { $0 < 0x80 }
        }
    }

    /// Case folded only: accents and widths stay, as they did in the search this replaces.
    static func fold(_ text: String) -> [UInt8] {
        Array(text.precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: .current).utf8)
    }

    /// True when the query is in the title or any alternative title.
    public static func matches(_ query: Query, title: String, alternativeTitles: [String] = []) -> Bool {
        // An empty query answers as the old comparison did; the Library never searches for one.
        if !query.bytes.isEmpty {
            let key = memo.key(title: title, alternativeTitles: alternativeTitles)
            guard contains(key.bytes, query.bytes) else { return false }
            if key.ascii, query.ascii { return true }
        }
        return ([title] + alternativeTitles).contains { $0.localizedCaseInsensitiveContains(query.text) }
    }

    /// Byte search: first byte, then the rest. Titles are short, so nothing cleverer pays for itself.
    static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty else { return true }
        guard haystack.count >= needle.count else { return false }
        return haystack.withUnsafeBufferPointer { text in
            needle.withUnsafeBufferPointer { word in
                let first = word[0]
                let lastStart = text.count - word.count
                var start = 0
                while start <= lastStart {
                    if text[start] == first {
                        var offset = 1
                        while offset < word.count, text[start + offset] == word[offset] { offset += 1 }
                        if offset == word.count { return true }
                    }
                    start += 1
                }
                return false
            }
        }
    }

    private static let memo = KeyMemo()
}

/// Folded titles by series, safe from any thread. Emptied once it holds `limit` series, so it stays small; the Library
/// builds the same series on every keystroke, so after the first one each is a lookup.
private final class KeyMemo: @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: TitleSearch.Key] = [:]
    private let limit = 20_000

    func key(title: String, alternativeTitles: [String]) -> TitleSearch.Key {
        // A NUL can't be typed into a search, so no match runs from one title into the next.
        let joined = ([title] + alternativeTitles).joined(separator: "\u{0}")
        lock.lock()
        if let known = keys[joined] {
            lock.unlock()
            return known
        }
        lock.unlock()
        let folded = TitleSearch.Key(joined)
        lock.lock()
        if keys.count >= limit { keys.removeAll(keepingCapacity: true) }
        keys[joined] = folded
        lock.unlock()
        return folded
    }
}
