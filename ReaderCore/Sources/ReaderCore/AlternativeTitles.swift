import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// A series description with the "Alternative Titles" block lifted out.
public struct SeriesDescription: Equatable, Sendable {
    public var summary: String
    public var alternativeTitles: [String]

    private static let heading = try! NSRegularExpression(
        pattern: #"^\s*(?:also known as|alternative titles?|alternative names|alternative|alt titles?|alt names|associated names|other names|other titles|aka)\s*(?::\s*|$)(.*)$"#,
        options: [.caseInsensitive])
    private static let separators = [" • ", "•", " / ", "; ", " | ", ", "]

    /// Splits `raw` into the summary and the alternative titles listed under a heading such as
    /// "Alternative Titles:". `extraTitles` (a source's own field) go first; `title` is dropped from the list.
    /// shortcut: a heading needs a colon or its own line, so "Alternative history..." stays prose.
    public static func parse(_ raw: String, title: String? = nil, extraTitles: [String] = []) -> SeriesDescription {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var kept: [String] = []
        var listed: [String] = []
        var inList = false
        var found = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !found, let match = heading.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) {
                found = true
                inList = true
                listed.append(String(trimmed[Range(match.range(at: 1), in: trimmed)!]))
            } else if inList, trimmed.isEmpty || looksLikeProse(trimmed) {
                // A blank line or a sentence ends the list: a heading can run straight into the story.
                inList = false
                kept.append(trimmed)
            } else if inList {
                listed.append(trimmed)
            } else {
                kept.append(trimmed)
            }
        }
        var seen = Set<String>()
        let mainTitle = title?.trimmingCharacters(in: .whitespaces).lowercased()
        let titles = (extraTitles + listed.flatMap(split)).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.lowercased() != mainTitle && seen.insert($0.lowercased()).inserted }
        let summary = kept.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return SeriesDescription(summary: summary, alternativeTitles: titles)
    }

    /// A line that ends like a sentence, or runs long with no separator, is story text rather than titles.
    private static func looksLikeProse(_ line: String) -> Bool {
        if let last = line.last, ".!?".contains(last) { return true }
        return line.split(separator: " ").count > 8 && !separators.contains { line.contains($0) }
    }

    private static func split(_ line: String) -> [String] {
        separators.reduce([line]) { parts, separator in parts.flatMap { $0.components(separatedBy: separator) } }
    }
}

public enum TitleLanguage {
    /// A language code such as "en", "ko", "ja", "zh", "vi", or "und" when it can't be told.
    public static func tag(_ title: String) -> String {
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
        ([title] + alternativeTitles).contains { $0.localizedCaseInsensitiveContains(query) }
    }
}
