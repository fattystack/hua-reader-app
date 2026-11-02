import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// A series description with the "Alternative Titles" block and the leading stats line lifted out.
public struct SeriesDescription: Equatable, Sendable {
    public struct Stat: Equatable, Sendable {
        public var label: String
        public var value: String
    }

    public var summary: String
    public var alternativeTitles: [String]
    /// "Rank: #3 • Rating: 9.91" at the top of the description, which is not part of the summary.
    public var stats: [Stat] = []

    private static let heading = try! NSRegularExpression(
        pattern: #"^\s*(?:also known as|alternat(?:iv)?e titles?|alternat(?:iv)?e names?|alternative|alt titles?|alt names|associated names|other names?|other titles|synonyms|aka)\s*(?::\s*|$)(.*)$"#,
        options: [.caseInsensitive])
    private static let separators = [" • ", "•", " / ", "; ", " | ", ", "]
    private static let bullet = try! NSRegularExpression(pattern: #"^[-•*]\s+(\S.*)$"#)
    private static let statPattern = try! NSRegularExpression(pattern: #"^([A-Za-z][A-Za-z ]{0,24}):\s*(\S.*)$"#)

    /// Splits `raw` into the summary, the leading stats line and the alternative titles: those listed under a
    /// heading such as "Alternative Titles:", and a closing run of bullet lines with or without a heading.
    /// `extraTitles` (a source's own field) go first; `title` is dropped from the list.
    /// shortcut: a heading needs a colon or its own line, so "Alternative history..." stays prose.
    /// shortcut: a closing run of 2+ bullets under 80 characters counts as titles, so a bulleted list of notes would too.
    /// shortcut: a bullet shaped "Label: value" never joins that run, so a title with a subtitle ("Solo Leveling: Ragnarok") at
    /// the end of a heading-less list keeps the whole list in the description; under a heading it is still a title.
    /// shortcut: a closing run under a line ending in ":" ("Official Translations:"), or holding a bullet that ends in ":",
    /// is a labelled list of links rather than titles, so a heading the pattern above misses keeps its list in the description.
    public static func parse(_ raw: String, title: String? = nil, extraTitles: [String] = []) -> SeriesDescription {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var kept: [String] = []
        var listed: [String] = []
        var stats: [Stat] = []
        var inList = false
        var found = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !found, let match = heading.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) {
                found = true
                inList = true
                listed.append(String(trimmed[Range(match.range(at: 1), in: trimmed)!]))
            } else if !inList, kept.allSatisfy(\.isEmpty), let leading = statLine(trimmed) {
                stats += leading
            } else if inList, trimmed.isEmpty || (bulletTitle(trimmed) == nil && looksLikeProse(trimmed)) {
                // A blank line or a sentence ends the list: a heading can run straight into the story.
                inList = false
                kept.append(trimmed)
            } else if inList {
                listed.append(trimmed)
            } else {
                kept.append(trimmed)
            }
        }
        dropLinkSection(&kept)
        var end = kept.count
        var closing: [String] = []
        while end > 0 {
            let line = kept[end - 1]
            if !line.isEmpty {
                // "- Translator: Kim" is a credit, not a title.
                guard let item = bulletTitle(line), labelled(item) == nil else { break }
                closing.insert(line, at: 0)
            }
            end -= 1
        }
        // A list under its own label ("Official Translations:") belongs to that label, and a bullet that is itself a
        // label ("- Korean:") makes the run a nested list of links, not titles.
        let label = kept[..<end].last { !$0.isEmpty }?.hasSuffix(":") ?? false
        let nested = closing.contains { $0.hasSuffix(":") }
        if closing.count >= 2, !label, !nested { kept.removeSubrange(end...); listed += closing }
        var seen = Set<String>()
        let mainTitle = title?.trimmingCharacters(in: .whitespaces).lowercased()
        let titles = (extraTitles + listed.flatMap(split)).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.lowercased() != mainTitle && seen.insert($0.lowercased()).inserted }
        let summary = kept.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return SeriesDescription(summary: summary, alternativeTitles: titles, stats: stats)
    }

    /// Removes a closing "---" section made only of labels ("Official Translations:") and short bullets: the link list a
    /// MangaDex-style description ends with, left as bare names once a source strips the links. Needs one label, so a
    /// bare bullet list after the rule is still read as titles.
    private static func dropLinkSection(_ kept: inout [String]) {
        guard let rule = kept.lastIndex(where: { $0.count >= 3 && Set($0).count == 1 && "-*_".contains($0.first!) }) else { return }
        let rest = kept[(rule + 1)...].filter { !$0.isEmpty }
        let isLabel = { (line: String) in line.hasSuffix(":") && line.count <= 40 && unbulleted(line) == nil }
        guard rest.contains(where: isLabel), rest.allSatisfy({ isLabel($0) || bulletTitle($0) != nil }) else { return }
        kept.removeSubrange(rule...)
    }

    /// What follows the "- ", "• " or "* " that starts `line`, or nil when it starts with none.
    private static func unbulleted(_ line: String) -> String? {
        bullet.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))
            .map { String(line[Range($0.range(at: 1), in: line)!]).trimmingCharacters(in: .whitespaces) }
    }

    /// The title in a bullet line when it is short enough to be one and does not read as a sentence, else nil.
    private static func bulletTitle(_ line: String) -> String? {
        unbulleted(line).flatMap { $0.count <= 80 && !$0.hasSuffix(".") ? $0 : nil }
    }

    /// "Rank: #3 • Rating: 9.91" as label and value pairs. Needs two or more, so a sentence with one colon is not a stats line.
    private static func statLine(_ line: String) -> [Stat]? {
        let parts = line.components(separatedBy: "•").map { $0.trimmingCharacters(in: .whitespaces) }
        let stats = parts.compactMap(labelled)
        return stats.count >= 2 && stats.count == parts.count ? stats : nil
    }

    /// "Rank: #3" as a label and a value, or nil when `part` is not shaped like that.
    private static func labelled(_ part: String) -> Stat? {
        guard let match = statPattern.firstMatch(in: part, range: NSRange(part.startIndex..., in: part)) else { return nil }
        return Stat(label: String(part[Range(match.range(at: 1), in: part)!]), value: String(part[Range(match.range(at: 2), in: part)!]))
    }

    /// A line that ends like a sentence, or runs long with no separator, is story text rather than titles.
    private static func looksLikeProse(_ line: String) -> Bool {
        if let last = line.last, ".!?".contains(last) { return true }
        return line.split(separator: " ").count > 8 && !separators.contains { line.contains($0) }
    }

    private static func split(_ line: String) -> [String] {
        // A bullet line is one title, whatever punctuation it holds.
        if let title = unbulleted(line) { return [title] }
        return separators.reduce([line]) { parts, separator in parts.flatMap { $0.components(separatedBy: separator) } }
    }
}

public enum TitleLanguage {
    /// Tags already worked out. The series page sorts every alternative title on each redraw, and the recognizer
    /// takes far longer than a lookup.
    private static let known = TagMemo()

    /// A language code such as "en", "ko", "ja", "zh", "vi", or "und" when it can't be told.
    public static func tag(_ title: String) -> String {
        if let tag = known.tag(for: title) { return tag }
        let tag = recognize(title)
        known.store(tag, for: title)
        return tag
    }

    /// Runs the language recognizer once in the background, so the first series page opened does not pay for loading it.
    public static func warmUp() {
        _ = recognize("The quick brown fox")
    }

    private static func recognize(_ title: String) -> String {
        let scalars = title.unicodeScalars
        func has(_ ranges: ClosedRange<UInt32>...) -> Bool {
            scalars.contains { scalar in ranges.contains { $0.contains(scalar.value) } }
        }
        if has(0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F) { return "ko" }
        if has(0x3040...0x30FF) { return "ja" }
        if has(0x4E00...0x9FFF, 0x3400...0x4DBF) { return "zh" }
        if has(0x0400...0x04FF) { return "ru" }
        if has(0x0E00...0x0E7F) { return "th" }
        if has(0x0600...0x06FF) { return "ar" }
        // ă đ ơ ư and the stacked-tone vowels exist only in Vietnamese.
        if has(0x0102...0x0103, 0x0110...0x0111, 0x01A0...0x01A1, 0x01AF...0x01B0, 0x1EA0...0x1EF9) { return "vi" }
        let ascii = scalars.allSatisfy { $0.isASCII }
        // One plain word is a romanised name ("Temppal"), too short for the recognizer to judge.
        if ascii && !title.contains(" ") { return "en" }
        #if canImport(NaturalLanguage)
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(title)
        if let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence >= 0.5 {
            return String(language.rawValue.prefix { $0 != "-" })
        }
        #endif
        return ascii ? "en" : "und"
    }
}

/// Title to language tag, safe from any thread. Emptied once it holds `limit` titles, so it stays small.
private final class TagMemo: @unchecked Sendable {
    private let lock = NSLock()
    private var tags: [String: String] = [:]
    private let limit = 4096

    func tag(for title: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return tags[title]
    }

    func store(_ tag: String, for title: String) {
        lock.lock()
        defer { lock.unlock() }
        if tags.count >= limit { tags.removeAll(keepingCapacity: true) }
        tags[title] = tag
    }
}

public struct TitlePreferences: Equatable, Sendable {
    public var languages: Set<String>
    public var hideOriginalLanguage: Bool

    public init(languages: Set<String>, hideOriginalLanguage: Bool = false) {
        self.languages = languages
        self.hideOriginalLanguage = hideOriginalLanguage
    }

    /// English plus the device language.
    public static var defaultLanguages: Set<String> {
        ["en", Locale.current.language.languageCode?.identifier ?? "en"]
    }

    /// From the comma-joined string kept in settings; empty means the defaults.
    public init(stored: String, hideOriginalLanguage: Bool = false) {
        let chosen = Set(stored.split(separator: ",").map(String.init))
        self.init(languages: chosen.isEmpty ? Self.defaultLanguages : chosen, hideOriginalLanguage: hideOriginalLanguage)
    }

    /// `shown` are the titles in the reader's languages, in order; everything else is `hidden`.
    public func split(_ titles: [String], sourceLanguage: String?) -> (shown: [String], hidden: [String]) {
        // Sources say "pt-BR", "zh-Hans" or "all"; only the language part compares with a tag.
        let source = sourceLanguage.map { $0.split(separator: "-").first.map { $0.lowercased() } ?? "" }.flatMap { $0 == "all" || $0.isEmpty ? nil : $0 }
        var shown: [String] = []
        var hidden: [String] = []
        for title in titles {
            let tag = TitleLanguage.tag(title)
            if languages.contains(tag) && !(hideOriginalLanguage && tag == source) { shown.append(title) } else { hidden.append(title) }
        }
        return (shown, hidden)
    }

    /// True when `query` is in the title or any alternative title, so hidden titles still match a search.
    public static func matches(_ query: String, title: String, alternativeTitles: [String] = []) -> Bool {
        TitleSearch.matches(TitleSearch.Query(query), title: title, alternativeTitles: alternativeTitles)
    }
}
