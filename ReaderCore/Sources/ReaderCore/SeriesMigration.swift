import Foundation

/// Title and chapter matching used when a library series is moved to another source.
public enum SeriesMigration {
    private static let brackets = #"\s*[\(\[][^\)\]]*[\)\]]"#

    /// The title with "(Digital)" / "[Scanlated]" style tags removed, so another source's search can find it.
    public static func searchTerm(_ title: String) -> String {
        let stripped = title.replacingOccurrences(of: brackets, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? title : stripped
    }

    /// Whether a title counts volumes or chapters, so a volume is never paired with a chapter.
    public enum Unit: Sendable { case volume, chapter }

    /// The number a title counts by: the one after "Ch."/"Chapter"/"#" (so "Ch. 5 Part 2" is chapter 5), else after
    /// "Vol."/"Volume"/"v", else the last number. Bare numbers count as chapters. Bracketed tags such as "(2019)" are ignored.
    public static func chapterKey(_ title: String) -> (unit: Unit, number: Double)? {
        let clean = title.replacingOccurrences(of: brackets, with: "", options: .regularExpression)
        let number = #"\.?\s*(\d+(?:\.\d+)?)"#
        for (unit, label) in [(Unit.chapter, #"(?i)\b(?:ch(?:apter)?|ep(?:isode)?)"#), (.chapter, "#"), (.volume, #"(?i)\b(?:vol(?:ume)?|tome|v)"#)] {
            if let range = clean.range(of: label + number, options: .regularExpression),
               let digits = clean[range].firstMatch(of: /\d+(?:\.\d+)?/), let value = Double(digits.output) {
                return (unit, value)
            }
        }
        return clean.matches(of: /\d+(?:\.\d+)?/).last.flatMap { Double($0.output) }.map { (.chapter, $0) }
    }

    /// For each local chapter, the index of the target chapter with the same unit and number (each target used once), else nil.
    public static func match(local: [String], target: [String]) -> [Int?] {
        var byKey: [String: Int] = [:]
        func key(_ title: String) -> String? { chapterKey(title).map { "\($0.unit)-\($0.number)" } }
        for (index, title) in target.enumerated() {
            if let key = key(title), byKey[key] == nil { byKey[key] = index }
        }
        return local.map { title in key(title).flatMap { byKey.removeValue(forKey: $0) } }
    }

    /// The title each local chapter ends up with, and how many lined up with the target. A chapter already titled like its match
    /// counts as matched; one whose match is taken by a separate `existing` record keeps its old title (no duplicates).
    public static func retitle(local: [String], target: [String], existing: Set<String>) -> (titles: [String], matched: Int) {
        var matched = 0
        let titles = zip(local, match(local: local, target: target)).map { title, index -> String in
            guard let index else { return title }
            if target[index] == title { matched += 1; return title }
            if existing.contains(target[index]) { return title }
            matched += 1
            return target[index]
        }
        return (titles, matched)
    }
}
