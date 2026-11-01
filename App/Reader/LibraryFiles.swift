import Foundation
import ReaderCore

enum LibraryFiles {
    /// Looked up once: page URLs are built for every chapter of a series on each reader redraw.
    private static let rootURL: URL = {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Library", isDirectory: true)
    }()

    static func root() -> URL { rootURL }

    static func directory(id: UUID, root: URL? = nil) -> URL {
        (root ?? self.root()).appendingPathComponent(id.uuidString, isDirectory: true)
    }

    static func readManifest(id: UUID) throws -> ComicManifest {
        let url = directory(id: id).appendingPathComponent("manifest.json")
        return try ComicManifest.decode(try Data(contentsOf: url))
    }

    /// A novel's EPUB, kept whole next to its `novel.json`.
    static func novelURL(id: UUID, root: URL? = nil) -> URL {
        directory(id: id, root: root).appendingPathComponent(NovelManifest.bookFileName, isDirectory: false)
    }

    static func readNovelManifest(id: UUID) throws -> NovelManifest {
        let url = directory(id: id).appendingPathComponent(NovelManifest.fileName)
        return try NovelManifest.decode(try Data(contentsOf: url))
    }

    /// True when the item's files are on this device: a comic's page manifest or a novel's manifest.
    static func hasFiles(id: UUID) -> Bool {
        let folder = directory(id: id)
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent("manifest.json").path)
            || FileManager.default.fileExists(atPath: folder.appendingPathComponent(NovelManifest.fileName).path)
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
        Backup.isSafeFileName(file)
    }
}
