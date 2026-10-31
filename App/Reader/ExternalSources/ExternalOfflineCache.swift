import CryptoKit
import Foundation

/// What sources last answered, kept in Application Support so covers, chapter lists and page lists still show
/// without a connection. The system never purges this folder, unlike Caches.
// Only covers of Library series and opened series pages are kept here; browse and search covers go to Caches.
// shortcut: kept entries are never evicted or refreshed; add a size cap or a refetch if that ever matters.
enum ExternalOfflineCache {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SourceCache", isDirectory: true)
    }

    private static func hash(_ parts: [String]) -> String {
        SHA256.hash(data: Data(parts.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func file(_ kind: String, _ parts: String...) -> URL {
        root.appendingPathComponent(kind, isDirectory: true).appendingPathComponent(hash(parts), isDirectory: false)
    }

    private static func write(_ data: Data, to url: URL) {
        let folder = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var top = root
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? top.setResourceValues(values)
            try data.write(to: url, options: .atomic)
        } catch {}
    }

    private static func read<T: Decodable>(_ type: T.Type, at url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func store<T: Encodable>(_ value: T, at url: URL) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        write(data, to: url)
    }

    // MARK: Covers

    // NSCache is thread-safe.
    nonisolated(unsafe) private static let memory: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 40 * 1024 * 1024
        return cache
    }()

    /// Browse and search covers: Caches, so iOS can reclaim them when storage runs low.
    private static func passingCover(pkg: String, url: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SourceCovers", isDirectory: true)
            .appendingPathComponent(hash([pkg, url]), isDirectory: false)
    }

    /// The saved cover. With `keep` (a Library series, or the series page open), a cover found only in Caches
    /// is moved to the kept folder, so it is still there offline after iOS clears Caches.
    static func cover(pkg: String, url: String, keep: Bool) -> Data? {
        let key = "\(pkg)\n\(url)" as NSString
        let kept = file("covers", pkg, url)
        if let hit = memory.object(forKey: key) {
            if keep, !FileManager.default.fileExists(atPath: kept.path) { write(hit as Data, to: kept) }
            return hit as Data
        }
        if let data = try? Data(contentsOf: kept) {
            memory.setObject(data as NSData, forKey: key, cost: data.count)
            return data
        }
        let passing = passingCover(pkg: pkg, url: url)
        guard let data = try? Data(contentsOf: passing) else { return nil }
        memory.setObject(data as NSData, forKey: key, cost: data.count)
        if keep {
            write(data, to: kept)
            try? FileManager.default.removeItem(at: passing)
        }
        return data
    }

    static func saveCover(_ data: Data, pkg: String, url: String, keep: Bool) {
        memory.setObject(data as NSData, forKey: "\(pkg)\n\(url)" as NSString, cost: data.count)
        if keep {
            write(data, to: file("covers", pkg, url))
        } else {
            let passing = passingCover(pkg: pkg, url: url)
            try? FileManager.default.createDirectory(at: passing.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: passing, options: .atomic)
        }
    }

    // MARK: Series details and chapters

    static func update(pkg: String, source: Int, seriesURL: String) -> ExternalUpdate? {
        read(ExternalUpdate.self, at: file("series", pkg, String(source), seriesURL))
    }

    static func saveUpdate(_ update: ExternalUpdate, pkg: String, source: Int, seriesURL: String) {
        store(update, at: file("series", pkg, String(source), seriesURL))
    }

    // MARK: Chapter page lists (the streamed images themselves stay in Caches, under the reader's folder)

    static func pages(pkg: String, source: Int, chapter: ExternalChapter) -> [ExternalPage]? {
        read([ExternalPage].self, at: file("pages", pkg, String(source), chapter.url))
    }

    static func savePages(_ pages: [ExternalPage], pkg: String, source: Int, chapter: ExternalChapter) {
        store(pages, at: file("pages", pkg, String(source), chapter.url))
    }
}
