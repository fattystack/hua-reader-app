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

    /// The chapter or volume number: the last number in the title, ignoring bracketed tags such as "(2019)".
    public static func chapterNumber(_ title: String) -> Double? {
        let clean = title.replacingOccurrences(of: brackets, with: "", options: .regularExpression)
        let found = clean.matches(of: /\d+(?:\.\d+)?/)
        return found.last.flatMap { Double($0.output) }
    }

    /// For each local chapter, the index of the target chapter with the same number (each target used once), else nil.
    public static func match(local: [String], target: [String]) -> [Int?] {
        var byNumber: [Double: Int] = [:]
        for (index, title) in target.enumerated() {
            if let number = chapterNumber(title), byNumber[number] == nil { byNumber[number] = index }
        }
        return local.map { title in
            chapterNumber(title).flatMap { byNumber.removeValue(forKey: $0) }
        }
    }
}
