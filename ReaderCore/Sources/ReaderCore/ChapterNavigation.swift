import Foundation

/// A chapter in reading order. `title` is the raw chapter title, used to recover a number.
public struct ReaderChapter: Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

/// Which chapter comes before or after the one on screen.
public enum ChapterNavigation {
    /// Oldest-first reading order. The caller passes chapters already oldest-first (see `SeriesChapterOrder`).
    /// Numbers are parsed once. The list is sorted by those numbers only when every title has one, volumes before
    /// chapters. A prologue or oneshot stays where the caller put it.
    public static func readingOrder(_ chapters: [ReaderChapter]) -> [ReaderChapter] {
        let keys = chapters.map { SeriesMigration.chapterKey($0.title) }
        guard keys.allSatisfy({ $0 != nil }) else { return chapters }
        return chapters.enumerated().sorted { lhs, rhs in
            let left = keys[lhs.offset]!
            let right = keys[rhs.offset]!
            if left.unit != right.unit { return left.unit == .volume }
            if left.number != right.number { return left.number < right.number }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// The chapter before `id` in `chapters`, which is already in reading order. Nil at the start or when `id` is absent.
    public static func previous(of id: String, in chapters: [ReaderChapter]) -> ReaderChapter? {
        guard let index = chapters.firstIndex(where: { $0.id == id }), index > 0 else { return nil }
        return chapters[index - 1]
    }

    /// The chapter after `id` in `chapters`, which is already in reading order. Nil at the end or when `id` is absent.
    public static func next(of id: String, in chapters: [ReaderChapter]) -> ReaderChapter? {
        guard let index = chapters.firstIndex(where: { $0.id == id }), chapters.index(after: index) < chapters.endIndex else { return nil }
        return chapters[chapters.index(after: index)]
    }

    /// Neighbors after `readingOrder`. This is the lookup the reader uses.
    public static func neighbors(of id: String, in chapters: [ReaderChapter]) -> (previous: ReaderChapter?, next: ReaderChapter?) {
        let ordered = readingOrder(chapters)
        return (previous(of: id, in: ordered), next(of: id, in: ordered))
    }

    /// "Chapter 12 - The Lighthouse" and "Ch. 12 · The Lighthouse" both become "Ch. 12 · The Lighthouse".
    /// A title with no chapter number is returned unchanged.
    public static func displayTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let split = splitChapter(trimmed) else { return trimmed }
        guard let name = split.name, !name.isEmpty else { return "Ch. \(format(split.number))" }
        return "Ch. \(format(split.number)) · \(name)"
    }

    /// "Riptide" from "Ch 13: Riptide". Nil when the title has no number or no name after it.
    public static func chapterName(_ title: String) -> String? {
        splitChapter(title.trimmingCharacters(in: .whitespacesAndNewlines))?.name
    }

    /// "Ch. 12" or "Vol. 2" for the title capsule. The raw title when it has no number.
    public static func barLabel(_ title: String) -> String {
        guard let key = SeriesMigration.chapterKey(title) else { return title }
        let prefix = key.unit == .volume ? "Vol." : "Ch."
        return "\(prefix) \(format(key.number))"
    }

    /// "Ch 13" for the vertical pull label. Volumes and unnumbered titles use `barLabel`.
    public static func pullLabel(_ title: String) -> String {
        guard let key = SeriesMigration.chapterKey(title), key.unit == .chapter else { return barLabel(title) }
        return "Ch \(format(key.number))"
    }

    private static func splitChapter(_ title: String) -> (number: Double, name: String?)? {
        let named = #/^(?i)(?:ch(?:apter)?|ep(?:isode)?)\.?\s*(?<num>\d+(?:\.\d+)?)(?:\s*[-–—:·|]\s*|\s+)(?<name>.+)$/#
        if let match = title.wholeMatch(of: named), let number = Double(match.num) {
            let name = String(match.name).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return (number, name) }
        }
        let only = #/^(?i)(?:ch(?:apter)?|ep(?:isode)?|#)?\.?\s*(?<num>\d+(?:\.\d+)?)$/#
        if let match = title.wholeMatch(of: only), let number = Double(match.num) {
            return (number, nil)
        }
        return nil
    }

    static func format(_ number: Double) -> String {
        guard number.isFinite else { return "0" }
        if number == number.rounded(), let value = Int(exactly: number.rounded()) {
            return String(value)
        }
        return String(number)
    }
}

/// Vertical pull-to-next resistance. Progress is the damped offset divided by 80pt.
public enum ChapterPull {
    public static let threshold: CGFloat = 80
    public static let resistance: CGFloat = 120

    /// `(1 − 1/(x·0.55/d + 1))·d` with d = 120. `x` is finger travel.
    public static func dampedOffset(fingerTravel x: CGFloat, resistance d: CGFloat = resistance) -> CGFloat {
        guard x > 0, d > 0 else { return 0 }
        return (1 - 1 / (x * 0.55 / d + 1)) * d
    }

    /// Finger travel recovered from UIKit's rubber band, whose resistance is about the viewport height.
    public static func fingerTravel(overscroll: CGFloat, viewport: CGFloat) -> CGFloat {
        guard overscroll > 0, viewport > 0 else { return 0 }
        let over = min(overscroll, viewport * 0.999)
        return (1 / (1 - over / viewport) - 1) * viewport / 0.55
    }

    /// Damped offset for a SwiftUI scroll view's reported overscroll.
    public static func offset(overscroll: CGFloat, viewport: CGFloat) -> CGFloat {
        dampedOffset(fingerTravel: fingerTravel(overscroll: overscroll, viewport: viewport))
    }

    /// 0...1. Reaches 1 when the damped offset reaches 80pt. No smoothing.
    public static func progress(overscroll: CGFloat, viewport: CGFloat) -> CGFloat {
        min(max(offset(overscroll: overscroll, viewport: viewport) / threshold, 0), 1)
    }

    public static func isArmed(overscroll: CGFloat, viewport: CGFloat) -> Bool {
        offset(overscroll: overscroll, viewport: viewport) >= threshold - 0.5
    }

    /// Whether the arrow stays enlarged. Arming latches it; an eased-back pull keeps it until the pull is gone.
    /// The reader clears it when the finger lifts.
    public static func isHeld(_ held: Bool, armed: Bool, overscroll: CGFloat) -> Bool {
        armed || (held && overscroll > 0)
    }
}
