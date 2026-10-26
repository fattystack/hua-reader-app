import Foundation
import ReaderCore

enum LibraryFiles {
    static func root() -> URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Library", isDirectory: true)
    }

    static func directory(id: UUID, root: URL? = nil) -> URL {
        (root ?? self.root()).appendingPathComponent(id.uuidString, isDirectory: true)
    }

    static func readManifest(id: UUID) throws -> ComicManifest {
        let url = directory(id: id).appendingPathComponent("manifest.json")
        return try ComicManifest.decode(try Data(contentsOf: url))
    }

    /// Only a single path component we generated ourselves. Archive entry names never reach the disk.
    static func pageURL(id: UUID, file: String) -> URL? {
        guard isSafeFileName(file) else { return nil }
        return directory(id: id).appendingPathComponent(file, isDirectory: false)
    }

    static func remove(id: UUID) {
        try? FileManager.default.removeItem(at: directory(id: id))
    }

    static func isSafeFileName(_ file: String) -> Bool {
        !file.isEmpty && file != "." && file != ".." && !file.contains("/") && !file.contains("\\")
    }
}
