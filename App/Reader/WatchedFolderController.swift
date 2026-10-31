import Foundation
import ReaderCore
import SwiftData

/// One folder (for example in iCloud Drive) whose new CBZ, ZIP and PDF files are imported automatically.
@MainActor
@Observable
final class WatchedFolderController {
    private static let bookmarkKey = "watchedFolderBookmark"
    private static let seenKey = "watchedFolderSeen"

    var folderName: String?
    var message: String?
    var isChecking = false

    init() {
        folderName = Self.bookmark().flatMap { Self.resolve($0)?.url.lastPathComponent }
    }

    private static func bookmark() -> Data? { UserDefaults.standard.data(forKey: bookmarkKey) }

    private static func resolve(_ data: Data) -> (url: URL, stale: Bool)? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) else { return nil }
        return (url, stale)
    }

    /// Call with a URL from the folder picker (scope already started) or a plain URL in tests.
    func watch(_ url: URL) {
        let scope = SecurityScope(url)
        defer { scope.close() }
        guard let data = try? url.bookmarkData() else {
            message = "Couldn't remember that folder. Choose it again."
            return
        }
        UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.seenKey)
        folderName = url.lastPathComponent
        message = nil
    }

    func stop() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.seenKey)
        folderName = nil
        message = nil
    }

    /// Imports files that appeared since the last check. A file that fails to import is reported once, not retried.
    func check(importer: ImportController, context: ModelContext) async {
        guard let data = Self.bookmark(), !isChecking, !importer.isImporting else { return }
        isChecking = true
        defer { isChecking = false }
        guard let resolved = Self.resolve(data) else {
            message = "The watched folder is missing. Choose it again."
            return
        }
        let folder = SecurityScope(resolved.url)
        defer { folder.close() }
        if resolved.stale, let fresh = try? resolved.url.bookmarkData() {
            UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey)
        }
        folderName = resolved.url.lastPathComponent

        let url = resolved.url
        guard let files = await Task.detached(operation: { Self.list(url) }).value else {
            message = "Can't open \(url.lastPathComponent). Choose the folder again."
            return
        }
        message = nil
        let seen = Set(UserDefaults.standard.stringArray(forKey: Self.seenKey) ?? [])
        let new = WatchedFolder.newFiles(files.map(\.file), seen: seen, epub: Labs.novelsEnabled())
        guard !new.isEmpty else { return }
        // Keep only keys still in the folder so the set doesn't grow forever.
        let present = Set(files.map(\.file.key))
        UserDefaults.standard.set(Array(seen.intersection(present).union(new.map(\.key))), forKey: Self.seenKey)
        let tokens = new.map { SecurityScope(url.appendingPathComponent($0.name)) }
        await importer.importFiles(tokens, context: context)
    }

    private nonisolated static func list(_ folder: URL) -> [(file: WatchedFile, url: URL)]? {
        var coordinationError: NSError?
        var result: [(WatchedFile, URL)]?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: [], error: &coordinationError) { readURL in
            let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: readURL, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
            ) else { return }
            result = urls.compactMap { item in
                guard let values = try? item.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return nil }
                return (WatchedFile(
                    name: item.lastPathComponent,
                    size: Int64(values.fileSize ?? 0),
                    modified: values.contentModificationDate ?? .distantPast
                ), item)
            }
        }
        return coordinationError == nil ? result : nil
    }
}
