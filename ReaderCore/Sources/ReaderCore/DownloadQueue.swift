import Foundation

public struct DownloadItem: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case waiting, downloading, done, failed(String)
    }

    /// The download URL, so adding the same file twice is a no-op.
    public var id: String
    public var title: String
    public var series: String
    public var fileExtension: String
    public var state: State = .waiting
    /// Pages saved so far for a chapter fetched page by page; nil while the total isn't known.
    public var progress: Progress?

    public struct Progress: Equatable, Sendable {
        public var done: Int
        public var total: Int

        public init(done: Int, total: Int) {
            self.done = done
            self.total = total
        }

        /// 0...1, for a progress bar.
        public var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }
    }

    public init(id: String, title: String, series: String, fileExtension: String) {
        self.id = id
        self.title = title
        self.series = series
        self.fileExtension = fileExtension
    }

    /// The title the importer will give the comic, which is how a feed entry is matched to the library.
    public var fileStem: String { Self.stem(of: title) }

    /// Safe as a single path component: no separators, and never `.`, `..` or a hidden name, since server and source
    /// titles are untrusted.
    public static func stem(of title: String) -> String {
        let base = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .drop { $0 == "." }
        return base.isEmpty ? "Download" : String(base)
    }
}

public enum ChapterDownloadStatus: Equatable, Sendable { case notDownloaded, inProgress, downloaded }

/// Queue order and state for downloads, one at a time. No networking.
public struct DownloadQueueState: Equatable, Sendable {
    public private(set) var items: [DownloadItem] = []
    public private(set) var isPaused = false

    public init() {}

    public var hasWork: Bool {
        items.contains { $0.state == .waiting || $0.state == .downloading }
    }

    /// Skips files already queued or done. A failed one goes back to waiting.
    public mutating func add(_ new: [DownloadItem]) {
        for item in new {
            if let index = items.firstIndex(where: { $0.id == item.id }) {
                if case .failed = items[index].state { items[index].state = .waiting }
            } else {
                items.append(item)
            }
        }
    }

    /// The next waiting item, marked as downloading. Nil while paused or while one is already running.
    public mutating func startNext() -> DownloadItem? {
        guard !isPaused, !items.contains(where: { $0.state == .downloading }),
              let index = items.firstIndex(where: { $0.state == .waiting }) else { return nil }
        items[index].state = .downloading
        items[index].progress = nil
        return items[index]
    }

    public mutating func finish(_ id: String) { set(id, .done) }

    /// Only the running item takes progress, so a late report after a pause or finish is dropped.
    public mutating func progress(_ id: String, done: Int, total: Int) {
        guard total > 0, let index = items.firstIndex(where: { $0.id == id }), items[index].state == .downloading else { return }
        items[index].progress = .init(done: max(0, min(done, total)), total: total)
    }
    public mutating func fail(_ id: String, _ message: String) { set(id, .failed(message)) }

    public mutating func retry(_ id: String) {
        if let index = items.firstIndex(where: { $0.id == id }), case .failed = items[index].state {
            items[index].state = .waiting
        }
    }

    /// The running item, if any, goes back to waiting so resume picks it up again.
    public mutating func pause() {
        isPaused = true
        for index in items.indices where items[index].state == .downloading {
            items[index].state = .waiting
            items[index].progress = nil
        }
    }

    public mutating func resume() { isPaused = false }

    private mutating func set(_ id: String, _ state: DownloadItem.State) {
        if let index = items.firstIndex(where: { $0.id == id }) { items[index].state = state }
    }

    /// What a chapter row shows. In the library wins (it outlives the queue); else the queue's item decides.
    /// `stem` is the importer's title for the chapter, `library` the titles already imported.
    public static func status(of item: DownloadItem?, stem: String, library: Set<String>) -> ChapterDownloadStatus {
        if library.contains(stem) { return .downloaded }
        switch item?.state {
        case .waiting, .downloading: return .inProgress
        case .done: return .downloaded
        case .failed, nil: return .notDownloaded
        }
    }

    /// Zero-based positions for a 1-based inclusive range, in either order, clamped to `count`.
    public static func range(from: Int, to: Int, count: Int) -> [Int] {
        let low = max(1, min(from, to))
        let high = min(count, max(from, to))
        return low <= high ? Array((low - 1)..<high) : []
    }

    /// Positions of `titles` that are not in the library yet.
    public static func missing(_ titles: [String], inLibrary library: Set<String>) -> [Int] {
        titles.indices.filter { !library.contains(titles[$0]) }
    }

    /// Positions in `from...to` (1-based, counted over all of `titles`) that are not in the library yet.
    public static func range(from: Int, to: Int, titles: [String], inLibrary library: Set<String>) -> [Int] {
        range(from: from, to: to, count: titles.count).filter { !library.contains(titles[$0]) }
    }
}

/// Follows "next" links from `first`, stopping at a repeated page, after `maxPages`, or on an error.
/// Returns what was fetched so far plus the error, if any.
public func followPages<T>(
    from first: URL?, maxPages: Int = 200, isolation: isolated (any Actor)? = #isolation, fetch: (URL) async throws -> (items: [T], next: URL?)
) async -> (items: [T], error: Error?) {
    var all: [T] = []
    var seen = Set<URL>()
    var page = first
    while let url = page, seen.count < maxPages, seen.insert(url).inserted {
        do {
            let result = try await fetch(url)
            all += result.items
            page = result.next
        } catch {
            return (all, error)
        }
    }
    return (all, nil)
}
