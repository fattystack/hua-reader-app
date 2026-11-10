import Foundation

/// One text chapter of a novel: a document in the EPUB's reading order. The text counterpart of a page list entry.
public struct NovelChapter: Codable, Equatable, Sendable, Identifiable {
    /// The XHTML document's path inside the EPUB (its zip entry name, percent-decoded).
    public var path: String
    /// From the book's table of contents; nil when the navigation does not name this document.
    public var title: String?
    /// Characters of text in the document, for the time-left estimate. 0 when unknown.
    public var characters: Int

    public init(path: String, title: String?, characters: Int = 0) {
        self.path = path
        self.title = title
        self.characters = characters
    }

    public var id: String { path }

    /// The title, or "Section 3" for a document the table of contents skipped.
    public func displayTitle(index: Int) -> String {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Section \(index + 1)" : trimmed
    }
}

/// `novel.json` next to `book.epub` in a novel's library folder. The comic manifest's text counterpart.
public struct NovelManifest: Codable, Equatable, Sendable {
    public static let fileName = "novel.json"
    public static let bookFileName = "book.epub"

    public var version: Int
    public var title: String
    public var author: String?
    public var language: String?
    public var chapters: [NovelChapter]

    public init(title: String, author: String?, language: String?, chapters: [NovelChapter]) {
        self.version = 1
        self.title = title
        self.author = author
        self.language = language
        self.chapters = chapters
    }

    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> NovelManifest {
        try JSONDecoder().decode(NovelManifest.self, from: data)
    }

    /// Characters left to read from `location` to the end of the book.
    public func charactersLeft(from location: NovelLocation) -> Int {
        guard !chapters.isEmpty else { return 0 }
        let index = min(max(location.chapter, 0), chapters.count - 1)
        let rest = chapters[(index + 1)...].reduce(0) { $0 + max($1.characters, 0) }
        return Int(Double(max(chapters[index].characters, 0)) * (1 - location.progression)) + rest
    }
}

/// Where the reader is inside a novel: a chapter index and how far through it (0...1).
public struct NovelLocation: Equatable, Sendable {
    public var chapter: Int
    public var progression: Double

    public init(chapter: Int, progression: Double) {
        self.chapter = max(0, chapter)
        self.progression = progression.isFinite ? min(1, max(0, progression)) : 0
    }

    public static let start = NovelLocation(chapter: 0, progression: 0)

    /// The same location with the chapter kept inside the book.
    public func clamped(chapterCount: Int) -> NovelLocation {
        guard chapterCount > 0 else { return .start }
        return NovelLocation(chapter: min(chapter, chapterCount - 1), progression: progression)
    }

    /// Position across the whole book, 0...1, each chapter counting the same.
    public func total(chapterCount: Int) -> Double {
        guard chapterCount > 0 else { return 0 }
        let inside = clamped(chapterCount: chapterCount)
        return min(1, (Double(inside.chapter) + inside.progression) / Double(chapterCount))
    }

    /// True at the end of the last chapter.
    public func isAtEnd(chapterCount: Int) -> Bool {
        chapterCount > 0 && chapter >= chapterCount - 1 && progression >= 0.999
    }
}

/// The chapters a novel reader finishes, for tracking: one read to its end from earlier in it, or one read straight on
/// from into the next. Arriving somewhere at a chapter's end (a step back opens the previous chapter there) finishes
/// nothing. Each chapter at most once, and none before a chapter already counted.
public struct NovelChapterFinishes: Equatable, Sendable {
    /// The furthest chapter counted so far.
    public private(set) var furthest: Int?
    private var last: NovelLocation?
    /// The reader came into the chapter it is in at that chapter's end, and hasn't been anywhere else in it since: going
    /// on to the next chapter from there is not having read it.
    private var arrivedAtEnd = false

    public init() {}

    /// The chapter `location` shows was just finished, or nil.
    public mutating func finished(at location: NovelLocation) -> Int? {
        defer { last = location }
        let atEnd = location.progression >= Self.end
        guard let last else {
            arrivedAtEnd = atEnd
            return nil
        }
        if location.chapter != last.chapter {
            let readOn = location.chapter == last.chapter + 1 && !arrivedAtEnd
            arrivedAtEnd = atEnd
            return readOn ? count(last.chapter) : nil
        }
        if !atEnd {
            arrivedAtEnd = false
            return nil
        }
        return last.progression < Self.end ? count(location.chapter) : nil
    }

    /// `chapter` as finished, unless it or a later one is counted already: for an end the reader reports itself.
    public mutating func count(_ chapter: Int) -> Int? {
        guard chapter >= 0, chapter > (furthest ?? -1) else { return nil }
        furthest = chapter
        return chapter
    }

    static let end = 0.999
}

public enum NovelProgress {
    /// Characters a reader gets through in a minute; about 250 words at five and a half letters plus a space.
    public static let charactersPerMinute = 1_400

    /// The novel's reading progress for the library: a percentage until the last chapter's end, which finishes it.
    public static func reading(location: NovelLocation, chapterCount: Int, hasBeenRead: Bool) -> ReadingProgress {
        guard hasBeenRead, chapterCount > 0 else { return .unread }
        if location.isAtEnd(chapterCount: chapterCount) { return .finished }
        let percent = Int((location.total(chapterCount: chapterCount) * 100).rounded())
        return .reading(percent: min(99, max(0, percent)))
    }

    /// Whole minutes left for `characters`, never below one while anything is left.
    public static func minutesLeft(characters: Int) -> Int {
        guard characters > 0 else { return 0 }
        return max(1, Int((Double(characters) / Double(charactersPerMinute)).rounded()))
    }

    /// "7 min left", "1 hr 5 min left", or nil when nothing is left.
    public static func timeLeftText(characters: Int) -> String? {
        let minutes = minutesLeft(characters: characters)
        guard minutes > 0 else { return nil }
        if minutes < 60 { return "\(minutes) min left" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) hr left" : "\(hours) hr \(rest) min left"
    }
}
