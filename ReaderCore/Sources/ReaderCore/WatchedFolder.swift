import Foundation

/// A file found in the watched folder.
public struct WatchedFile: Equatable, Sendable {
    public var name: String
    public var size: Int64
    public var modified: Date

    public init(name: String, size: Int64, modified: Date) {
        self.name = name
        self.size = size
        self.modified = modified
    }

    /// Identity of this version of the file; a replaced file gets a new key and imports again.
    public var key: String { "\(name)|\(size)|\(Int(modified.timeIntervalSince1970))" }
}

public enum WatchedFolder {
    /// Files worth importing that haven't been seen yet, sorted by name.
    /// shortcut: only CBZ/ZIP/PDF; loose images would merge into one comic, so they're skipped.
    public static func newFiles(_ files: [WatchedFile], seen: Set<String>, epub: Bool = false) -> [WatchedFile] {
        files
            .filter { file in
                guard !file.name.hasPrefix(".") else { return false }
                switch PageList.kind(forFileName: file.name, epub: epub) {
                case .archive, .pdf, .epub: return !seen.contains(file.key)
                case .image, .unsupported: return false
                }
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
