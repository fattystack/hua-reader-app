import CryptoKit
import Foundation
import Observation
import ReaderCore

/// Chapters of plugin novels kept on the device, so they open without the source. One folder per novel under
/// Application Support/NovelDownloads, one file per chapter holding the text the plugin returned. Names are hashes of
/// the plugin id, the novel's path and the chapter's path, so nothing a site sends becomes a file name.
enum NovelChapterStore {
    static func root() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("NovelDownloads", isDirectory: true)
    }

    static func hash(_ text: String) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var hex = [UInt8]()
        hex.reserveCapacity(32)
        for byte in SHA256.hash(data: Data(text.utf8)).prefix(16) {
            hex.append(digits[Int(byte >> 4)])
            hex.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: hex, as: UTF8.self)
    }

    /// The key a novel's downloads are kept and looked up under.
    static func novelKey(pluginID: String, novelPath: String) -> String {
        hash(pluginID + "\n" + novelPath)
    }

    static func folder(novelKey: String) -> URL {
        root().appendingPathComponent(novelKey, isDirectory: true)
    }

    static func fileName(chapterPath: String) -> String { hash(chapterPath) + ".html" }

    static func fileURL(novelKey: String, chapterPath: String) -> URL {
        folder(novelKey: novelKey).appendingPathComponent(fileName(chapterPath: chapterPath), isDirectory: false)
    }

    static func read(novelKey: String, chapterPath: String) -> String? {
        guard let data = try? Data(contentsOf: fileURL(novelKey: novelKey, chapterPath: chapterPath)) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ body: String, novelKey: String, chapterPath: String) throws {
        let folder = folder(novelKey: novelKey)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = fileURL(novelKey: novelKey, chapterPath: chapterPath)
        try Data(body.utf8).write(to: url, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// The novel's page as last fetched, kept beside its downloads so they can be listed and opened offline.
    /// `fetchedAt` dates the file when its list wasn't fetched just now (see `readSavedDetail`).
    static func saveDetail(_ detail: NovelPluginDetail, novelKey: String, fetchedAt: Date? = nil) {
        guard let data = try? JSONEncoder().encode(detail) else { return }
        let folder = folder(novelKey: novelKey)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder.appendingPathComponent("novel.json", isDirectory: false)
        try? data.write(to: url, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        if let fetchedAt { try? FileManager.default.setAttributes([.modificationDate: fetchedAt], ofItemAtPath: url.path) }
    }

    /// When the newest saved copy of the novel's page was fetched; nil when there is none.
    static func newestFetch(novelKey: String) -> Date? {
        detailCopies(novelKey: novelKey).compactMap { url in
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }.max()
    }

    static func readDetail(novelKey: String) -> NovelPluginDetail? {
        let url = folder(novelKey: novelKey).appendingPathComponent("novel.json", isDirectory: false)
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(NovelPluginDetail.self, from: $0) }
    }

    /// The novel's page as last fetched, for any novel opened, so its page shows at once next time. Kept under Caches:
    /// the system may clear it, and then the page simply loads from the source. A Library novel's goes to
    /// `libraryDetailURL` instead.
    static func cachedDetailURL(novelKey: String) -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("NovelDetails", isDirectory: true).appendingPathComponent(novelKey + ".json")
    }

    static func saveCachedDetail(_ detail: NovelPluginDetail, novelKey: String) {
        guard let data = try? JSONEncoder().encode(detail) else { return }
        let url = cachedDetailURL(novelKey: novelKey)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// A Library novel's page as last fetched, under Application Support so the system never clears it.
    static func libraryDetailURL(novelKey: String) -> URL {
        URL.applicationSupportDirectory.appending(path: "NovelDetails", directoryHint: .isDirectory).appending(path: novelKey + ".json")
    }

    private static func detailCopies(novelKey: String) -> [URL] {
        [
            cachedDetailURL(novelKey: novelKey), libraryDetailURL(novelKey: novelKey),
            folder(novelKey: novelKey).appendingPathComponent("novel.json", isDirectory: false),
        ]
    }

    /// The newest saved copy of the novel's page and when it was fetched. Each copy is written when the source answers,
    /// so its file date is when its list was fetched. Reads the disk: call it off the main thread.
    static func readSavedDetail(novelKey: String) -> (detail: NovelPluginDetail, fetchedAt: Date)? {
        let dated = detailCopies(novelKey: novelKey).compactMap { url -> (url: URL, date: Date)? in
            guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
            return (url, date)
        }
        for copy in dated.sorted(by: { $0.date > $1.date }) {
            if let data = try? Data(contentsOf: copy.url), let detail = try? JSONDecoder().decode(NovelPluginDetail.self, from: data) {
                return (detail, copy.date)
            }
        }
        return nil
    }

    /// The newest saved copy of the novel's page.
    static func readCachedDetail(novelKey: String) -> NovelPluginDetail? {
        readSavedDetail(novelKey: novelKey)?.detail
    }

    /// Saves what the source just answered: Application Support for a Library novel, Caches otherwise, and beside its
    /// downloads when there are any, so they still list offline.
    static func saveFetchedDetail(_ detail: NovelPluginDetail, novelKey: String, inLibrary: Bool, withDownloads: Bool) {
        if inLibrary {
            guard let data = try? JSONEncoder().encode(detail) else { return }
            let url = libraryDetailURL(novelKey: novelKey)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        } else {
            saveCachedDetail(detail, novelKey: novelKey)
        }
        if withDownloads { saveDetail(detail, novelKey: novelKey) }
    }

    /// A novel just added to the Library: its newest saved page is copied out of Caches, keeping its date, so it stays
    /// when the system clears Caches and its next refresh is still due on time.
    static func keepForLibrary(novelKey: String) {
        let kept = libraryDetailURL(novelKey: novelKey)
        let cached = cachedDetailURL(novelKey: novelKey)
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: cached.path) else { return }
        let date = { (url: URL) in (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
        if let keptDate = date(kept), let cachedDate = date(cached), keptDate >= cachedDate { return }
        try? fileManager.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fileManager.removeItem(at: kept)
        try? fileManager.copyItem(at: cached, to: kept)
    }

    /// The file names in a novel's folder: what is downloaded.
    static func files(novelKey: String) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder(novelKey: novelKey).path)) ?? []
        return Set(names.filter { $0.hasSuffix(".html") })
    }

    static func removeAll(novelKey: String) {
        try? FileManager.default.removeItem(at: folder(novelKey: novelKey))
    }
}

/// Downloads plugin novel chapters one at a time and keeps track of which are on the device. Shared by every novel
/// page, so a download keeps going when its page is closed.
@MainActor
@Observable
final class NovelDownloads {
    static let shared = NovelDownloads()

    struct Job: Equatable {
        var pluginID: String
        var novelKey: String
        var chapter: NovelPluginChapter
    }

    /// Downloaded chapter file names, by novel key. Filled for a novel by `load`.
    private(set) var downloaded: [String: Set<String>] = [:]
    /// Waiting and running chapters, by novel key: the chapter file names.
    private(set) var queued: [String: Set<String>] = [:]
    /// Why the last download failed; a failed chapter goes back to offering Download.
    private(set) var lastError: String?
    @ObservationIgnored private var jobs: [Job] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    /// File names by chapter path, so a series page drawing thousands of rows hashes each path once, not per redraw.
    @ObservationIgnored private var names: [String: String] = [:]

    func fileName(chapterPath: String) -> String {
        if let name = names[chapterPath] { return name }
        let name = NovelChapterStore.fileName(chapterPath: chapterPath)
        names[chapterPath] = name
        return name
    }

    /// Reads which chapters of a novel are on the device. Cheap; call when its page appears.
    func load(novelKey: String) {
        let files = NovelChapterStore.files(novelKey: novelKey)
        if downloaded[novelKey] != files { downloaded[novelKey] = files }
    }

    func status(novelKey: String, chapterPath: String) -> ChapterDownloadStatus {
        let name = fileName(chapterPath: chapterPath)
        if downloaded[novelKey]?.contains(name) == true { return .downloaded }
        if queued[novelKey]?.contains(name) == true { return .inProgress }
        return .notDownloaded
    }

    func count(novelKey: String) -> Int { downloaded[novelKey]?.count ?? 0 }

    /// True when any chapter of the novel is on the device or on its way.
    func hasAny(novelKey: String) -> Bool { count(novelKey: novelKey) > 0 || queued[novelKey]?.isEmpty == false }

    func add(_ chapters: [NovelPluginChapter], pluginID: String, novelKey: String) {
        var waiting = queued[novelKey] ?? []
        let done = downloaded[novelKey] ?? []
        for chapter in chapters {
            let name = fileName(chapterPath: chapter.path)
            guard !waiting.contains(name), !done.contains(name) else { continue }
            waiting.insert(name)
            jobs.append(Job(pluginID: pluginID, novelKey: novelKey, chapter: chapter))
        }
        queued[novelKey] = waiting
        lastError = nil
        pump()
    }

    /// Stops this novel's waiting downloads and deletes the ones on the device.
    func removeAll(novelKey: String) {
        jobs.removeAll { $0.novelKey == novelKey }
        queued[novelKey] = nil
        NovelChapterStore.removeAll(novelKey: novelKey)
        downloaded[novelKey] = []
    }

    private func pump() {
        guard task == nil else { return }
        task = Task {
            while let job = jobs.first {
                jobs.removeFirst()
                let name = fileName(chapterPath: job.chapter.path)
                do {
                    let body = try await NovelPluginRuntime.shared.chapter(job.pluginID, path: job.chapter.path)
                    let key = job.novelKey
                    let path = job.chapter.path
                    try await Task.detached { try NovelChapterStore.write(body, novelKey: key, chapterPath: path) }.value
                    // A removal while this one ran wins: only this chapter's file goes, so anything queued since stays.
                    if queued[job.novelKey]?.contains(name) == true {
                        downloaded[job.novelKey, default: []].insert(name)
                    } else {
                        try? FileManager.default.removeItem(at: NovelChapterStore.fileURL(novelKey: key, chapterPath: path))
                    }
                } catch {
                    lastError = error.localizedDescription
                }
                queued[job.novelKey]?.remove(name)
            }
            task = nil
        }
    }
}
