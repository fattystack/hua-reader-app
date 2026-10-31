import Foundation

public enum ImportFileKind: Equatable, Sendable {
    case archive
    case image
    case pdf
    /// An EPUB novel. Only reported when the caller allows it (the Labs switch); otherwise EPUB is unsupported.
    case epub
    case unsupported(String)
}

public enum PageList {
    public static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "gif", "bmp", "avif", "heic", "heif",
    ]
    public static let archiveExtensions: Set<String> = ["cbz", "zip"]
    public static let epubExtension = "epub"

    /// File name only, ignoring any directory components the picker included.
    public static func fileName(_ path: String) -> String {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        return normalized.split(separator: "/").last.map(String.init) ?? normalized
    }

    public static func fileExtension(_ path: String) -> String {
        let base = fileName(path)
        guard let dot = base.lastIndex(of: "."), dot != base.startIndex else { return "" }
        return base[base.index(after: dot)...].lowercased()
    }

    public static func stripExtension(_ path: String) -> String {
        let base = fileName(path)
        guard let dot = base.lastIndex(of: "."), dot != base.startIndex else { return base }
        return String(base[..<dot])
    }

    /// Page images we should show. Skips folders, `__MACOSX`, resource forks and dotfiles.
    public static func isPagePath(_ path: String) -> Bool {
        if path.hasSuffix("/") || path.hasSuffix("\\") { return false }
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        let parts = normalized.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.contains("__MACOSX") { return false }
        let base = parts.last ?? normalized
        if base.hasPrefix(".") { return false }
        return imageExtensions.contains(fileExtension(base))
    }

    /// `epub` says whether EPUB novels may be imported (More > Labs). Off, an EPUB is unsupported like any other file.
    public static func kind(forFileName name: String, epub: Bool = false) -> ImportFileKind {
        let base = fileName(name)
        let ext = fileExtension(base)
        if archiveExtensions.contains(ext) { return .archive }
        if imageExtensions.contains(ext) { return .image }
        if ext == "pdf" { return .pdf }
        if ext == epubExtension, epub { return .epub }
        let message: String
        switch ext {
        case "cbr", "rar":
            message = "\(base): CBR/RAR isn't supported yet. Convert it to CBZ."
        case "cb7", "7z":
            message = "\(base): CB7 isn't supported yet."
        default:
            message = "\(base): unsupported file type. Use CBZ, ZIP, PDF or images."
        }
        return .unsupported(message)
    }

    /// `p00001.jpg`. The archive's own path is never used as a file-system path.
    public static func storedPageFileName(index: Int, originalName: String) -> String {
        let ext = fileExtension(originalName)
        let suffix = ext.isEmpty ? "img" : ext
        return "p" + String(format: "%05d", index + 1) + "." + suffix
    }

    /// Shared prefix of a multi-image import, or `fallback` when there isn't a useful one.
    public static func title(forImageNames names: [String], fallback: String) -> String {
        let bases = names.map(fileName)
        guard let first = bases.first else { return fallback }
        if bases.count == 1 { return stripExtension(first) }
        var prefix = first
        for name in bases.dropFirst() {
            while !prefix.isEmpty && !name.hasPrefix(prefix) {
                prefix.removeLast()
            }
        }
        let stripped = stripTrailingIndex(prefix).trimmingCharacters(in: .whitespacesAndNewlines)
        if stripped.count >= 3 { return stripped }
        return fallback
    }

    public static func orderedPagePaths(_ paths: [String]) -> [String] {
        paths.filter(isPagePath).sorted { naturalCompare($0, $1) < 0 }
    }

    /// Pages to warm around `index`: the next two, then the previous one.
    public static func neighborIndices(around index: Int, count: Int) -> [Int] {
        guard count > 0 else { return [] }
        return [1, 2, 3, -1].compactMap { offset in
            let next = index + offset
            return (next >= 0 && next < count) ? next : nil
        }
    }

    /// Removes a trailing `[\s_\-.(\[]*\d*` suffix, the same shape the importer used before.
    static func stripTrailingIndex(_ value: String) -> String {
        let scalars = Array(value)
        var index = scalars.count
        while index > 0, isASCIIDigit(scalars[index - 1]) {
            index -= 1
        }
        while index > 0, isIndexSeparator(scalars[index - 1]) {
            index -= 1
        }
        return String(scalars[..<index])
    }

    private static func isASCIIDigit(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return false }
        return value.value >= 48 && value.value <= 57
    }

    private static func isIndexSeparator(_ character: Character) -> Bool {
        character.isWhitespace || character == "_" || character == "-" || character == "."
            || character == "(" || character == "["
    }
}
