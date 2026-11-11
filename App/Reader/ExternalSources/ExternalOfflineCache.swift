import CryptoKit
import Foundation

/// What sources last answered, kept in Application Support so covers, chapter lists and page lists still show
/// without a connection. The system never purges this folder, unlike Caches.
// Only covers of Library series and opened series pages are kept here; browse and search covers go to Caches.
// shortcut: kept entries are never evicted; add a size cap if that ever matters.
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

    /// NSCache keeps classes only.
    private final class Remembered: @unchecked Sendable {
        let update: ExternalUpdate
        init(_ update: ExternalUpdate) { self.update = update }
    }

    /// The series pages read or saved this launch, so opening one again needs no disk read and no decode.
    /// Each costs its chapter count, so a few long series cannot hold much memory.
    // NSCache is thread-safe.
    nonisolated(unsafe) private static let updates: NSCache<NSString, Remembered> = {
        let cache = NSCache<NSString, Remembered>()
        cache.totalCostLimit = 20_000
        return cache
    }()

    private static func remember(_ update: ExternalUpdate, key: NSString) {
        updates.setObject(Remembered(update), forKey: key, cost: max(1, update.chapters.count))
    }

    /// When a saved series page was last checked against its source, and a digest of what the source said.
    struct SeriesStamp: Codable, Sendable {
        var fetchedAt: Date
        /// SHA-256 of the stable encoding of the whole answer: details, chapters, and the source's memos.
        var digest: String
    }

    private final class RememberedStamp: @unchecked Sendable {
        let stamp: SeriesStamp
        init(_ stamp: SeriesStamp) { self.stamp = stamp }
    }

    // NSCache is thread-safe.
    nonisolated(unsafe) private static let stamps = NSCache<NSString, RememberedStamp>()

    /// Saves are encoded and written here, one at a time and in order: a list of thousands of chapters takes a while.
    private static let writes = DispatchQueue(label: "SourceCache.series", qos: .utility)

    private static func updateKey(pkg: String, source: Int, seriesURL: String) -> NSString {
        "\(pkg)\n\(source)\n\(seriesURL)" as NSString
    }

    /// The copy in memory, or nil. Never reads the disk, so a view can ask while it is being built.
    static func rememberedUpdate(pkg: String, source: Int, seriesURL: String) -> ExternalUpdate? {
        updates.object(forKey: updateKey(pkg: pkg, source: source, seriesURL: seriesURL))?.update
    }

    /// Reads and decodes the saved copy on a miss: call it off the main thread.
    static func update(pkg: String, source: Int, seriesURL: String) -> ExternalUpdate? {
        let key = updateKey(pkg: pkg, source: source, seriesURL: seriesURL)
        if let hit = updates.object(forKey: key) { return hit.update }
        guard let saved = read(ExternalUpdate.self, at: file("series", pkg, String(source), seriesURL)) else { return nil }
        remember(saved, key: key)
        return saved
    }

    /// The saved copy with every save queued before this call taken into account: from memory, else read from disk
    /// once those saves are written. For a copy just saved, which a long list can have pushed out of memory already.
    static func updateAfterSaves(pkg: String, source: Int, seriesURL: String) async -> ExternalUpdate? {
        if let hit = rememberedUpdate(pkg: pkg, source: source, seriesURL: seriesURL) { return hit }
        return await withCheckedContinuation { done in
            writes.async { done.resume(returning: update(pkg: pkg, source: source, seriesURL: seriesURL)) }
        }
    }

    /// Kept in memory at once; encoded and written to disk in the background.
    static func saveUpdate(_ update: ExternalUpdate, pkg: String, source: Int, seriesURL: String) {
        remember(update, key: updateKey(pkg: pkg, source: source, seriesURL: seriesURL))
        let url = file("series", pkg, String(source), seriesURL)
        writes.async { Self.store(update, at: url) }
    }

    /// The saved series page and its stamp; the stamp is nil for a page saved before stamps were kept.
    /// Reads the disk on a miss: call it off the main thread.
    static func saved(pkg: String, source: Int, seriesURL: String) -> (update: ExternalUpdate, stamp: SeriesStamp?)? {
        guard let cached = update(pkg: pkg, source: source, seriesURL: seriesURL) else { return nil }
        return (cached, stamp(pkg: pkg, source: source, seriesURL: seriesURL))
    }

    /// Reads the disk on a miss: call it off the main thread.
    static func stamp(pkg: String, source: Int, seriesURL: String) -> SeriesStamp? {
        let key = updateKey(pkg: pkg, source: source, seriesURL: seriesURL)
        if let hit = stamps.object(forKey: key) { return hit.stamp }
        guard let found = read(SeriesStamp.self, at: file("series-stamps", pkg, String(source), seriesURL)) else { return nil }
        stamps.setObject(RememberedStamp(found), forKey: key)
        return found
    }

    /// The same answer always gives the same digest: keys are sorted, so a memo's dictionary can't reorder it.
    static func digest(of update: ExternalUpdate) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(update) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Saves what the source answered unless the saved copy already holds exactly that, and notes either way that the
    /// source was just asked. True when the answer changed (or there was no saved copy), so the caller redraws only then.
    /// Encodes the whole answer for the digest: call it off the main thread.
    static func saveIfChanged(_ update: ExternalUpdate, pkg: String, source: Int, seriesURL: String, now: Date = .now) -> Bool {
        let answered = Self.digest(of: update)
        let old = Self.stamp(pkg: pkg, source: source, seriesURL: seriesURL)
        let key = updateKey(pkg: pkg, source: source, seriesURL: seriesURL)
        let page = Self.file("series", pkg, String(source), seriesURL)
        // The page itself must still be there (in memory, or on disk) for the stamp to stand for it.
        let held = updates.object(forKey: key) != nil || FileManager.default.fileExists(atPath: page.path)
        let unchanged = answered != nil && old?.digest == answered && held
        if !unchanged { saveUpdate(update, pkg: pkg, source: source, seriesURL: seriesURL) }
        let checked = SeriesStamp(fetchedAt: now, digest: answered ?? "")
        stamps.setObject(RememberedStamp(checked), forKey: key)
        // After the page's own write, on the same queue: a stamp never vouches for a page not yet on disk.
        let stampFile = Self.file("series-stamps", pkg, String(source), seriesURL)
        writes.async { Self.store(checked, at: stampFile) }
        return !unchanged
    }

    // MARK: Chapter page lists (the streamed images themselves stay in Caches, under the reader's folder)

    static func pages(pkg: String, source: Int, chapter: ExternalChapter) -> [ExternalPage]? {
        read([ExternalPage].self, at: file("pages", pkg, String(source), chapter.url))
    }

    static func savePages(_ pages: [ExternalPage], pkg: String, source: Int, chapter: ExternalChapter) {
        store(pages, at: file("pages", pkg, String(source), chapter.url))
    }
}
