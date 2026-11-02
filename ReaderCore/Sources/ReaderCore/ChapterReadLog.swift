import Foundation

/// The page a chapter was left on: 0-based `page` of `count` pages, `count` 0 when the reader did not know it.
public struct ChapterPagePosition: Codable, Equatable, Sendable {
    public var page: Int
    public var count: Int

    public init(page: Int, count: Int) {
        self.page = max(0, page)
        self.count = max(0, count)
    }

    /// "Page 14 of 22", or "Page 14" when the page count is not known.
    public var text: String { SeriesDetailCopy.pageText(page: page + 1, of: count) }
}

/// Where one chapter stands on a series page: unread, read, or in progress at a page.
public struct ChapterReadStatus: Equatable, Sendable {
    public var read: SeriesReadState
    /// The page the chapter was left on. Only a chapter in progress has one.
    public var position: ChapterPagePosition?

    public init(read: SeriesReadState, position: ChapterPagePosition? = nil) {
        self.read = read
        self.position = read == .inProgress ? position : nil
    }

    public static let unread = ChapterReadStatus(read: .unread)

    /// A downloaded copy's own progress, which the local reader keeps: read once its last page was reached, in progress
    /// at `lastPage` (0-based) after it was opened, unread before.
    public init(copyLastPage lastPage: Int, pageCount: Int, opened: Bool) {
        guard opened, pageCount > 0 else {
            self.init(read: .unread)
            return
        }
        if lastPage + 1 >= pageCount {
            self.init(read: .read)
        } else {
            self.init(read: .inProgress, position: ChapterPagePosition(page: lastPage, count: pageCount))
        }
    }

    /// This status together with the downloaded copy's. Read when either is. Otherwise in progress at the copy's page
    /// once the copy was opened (a downloaded chapter opens from the copy), else as this status says.
    public func merged(withCopy copy: ChapterReadStatus?) -> ChapterReadStatus {
        guard let copy else { return self }
        if read == .read || copy.read == .read { return ChapterReadStatus(read: .read) }
        if copy.read == .inProgress { return copy }
        return self
    }
}

/// Which chapters of a series were read, for a source that keeps no progress of its own (an installed extension).
/// Each chapter stands alone: reading one says nothing about the chapters before it. A chapter is read once the reader
/// reaches its last page or it is marked read, and it stays read when it is opened again.
public struct ChapterReadLog: Equatable, Sendable {
    /// The ids of the chapters that are read.
    public private(set) var read: Set<String>
    /// The chapters opened and not finished, by id: the page each was left on.
    public private(set) var pages: [String: ChapterPagePosition]

    public init(read: [String] = [], pages: [String: ChapterPagePosition] = [:]) {
        let finished = Set(read)
        self.read = finished
        self.pages = pages.filter { !finished.contains($0.key) }
    }

    /// The log as it was stored: `storedRead` and `storedPages` from an earlier log. Pages that cannot be read are dropped.
    public init(storedRead: [String], storedPages: Data?) {
        let pages = storedPages.flatMap { try? JSONDecoder().decode([String: ChapterPagePosition].self, from: $0) } ?? [:]
        self.init(read: storedRead, pages: pages)
    }

    /// The read ids, sorted, so a log that did not change is stored the same.
    public var storedRead: [String] { read.sorted() }

    /// The pages as JSON with sorted keys; nil when no chapter is part way.
    public var storedPages: Data? {
        guard !pages.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(pages)
    }

    public var isEmpty: Bool { read.isEmpty && pages.isEmpty }

    public func status(of id: String) -> ChapterReadStatus {
        if read.contains(id) { return ChapterReadStatus(read: .read) }
        if let position = pages[id] { return ChapterReadStatus(read: .inProgress, position: position) }
        return .unread
    }

    /// Notes that chapter `id` is open at the 0-based `page` of `pageCount` (0 when not known). Reaching the last page
    /// makes it read. A chapter that is already read stays read. Returns whether the log changed.
    @discardableResult
    public mutating func record(_ id: String, page: Int, pageCount: Int) -> Bool {
        guard !read.contains(id) else { return false }
        // A visit that does not know the page count keeps the one noted earlier.
        let count = pageCount > 0 ? pageCount : (pages[id]?.count ?? 0)
        if count > 0, page + 1 >= count {
            read.insert(id)
            pages[id] = nil
            return true
        }
        let position = ChapterPagePosition(page: page, count: count)
        guard pages[id] != position else { return false }
        pages[id] = position
        return true
    }

    /// Marks the chapters read by hand. Returns whether the log changed.
    @discardableResult
    public mutating func markRead(_ ids: [String]) -> Bool {
        var changed = false
        for id in ids {
            if read.insert(id).inserted { changed = true }
            if pages.removeValue(forKey: id) != nil { changed = true }
        }
        return changed
    }

    /// Makes the chapters unread again, page included. Returns whether the log changed.
    @discardableResult
    public mutating func markUnread(_ ids: [String]) -> Bool {
        var changed = false
        for id in ids {
            if read.remove(id) != nil { changed = true }
            if pages.removeValue(forKey: id) != nil { changed = true }
        }
        return changed
    }
}
