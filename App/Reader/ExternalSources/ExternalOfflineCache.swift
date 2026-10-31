import CryptoKit
import Foundation

/// What sources last answered, kept in Application Support so covers, chapter lists and page lists still show
/// without a connection. The system never purges this folder, unlike Caches.
// shortcut: entries are never evicted. Covers are small and a chapter list is a few KB; add a size cap if it ever grows.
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

    static func cover(pkg: String, url: String) -> Data? {
        let key = "\(pkg)\n\(url)" as NSString
        if let hit = memory.object(forKey: key) { return hit as Data }
        guard let data = try? Data(contentsOf: file("covers", pkg, url)) else { return nil }
        memory.setObject(data as NSData, forKey: key, cost: data.count)
        return data
    }

    static func saveCover(_ data: Data, pkg: String, url: String) {
        memory.setObject(data as NSData, forKey: "\(pkg)\n\(url)" as NSString, cost: data.count)
        write(data, to: file("covers", pkg, url))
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
