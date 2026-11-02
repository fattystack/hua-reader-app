import CryptoKit
import Foundation
import ReaderCore

/// Fetches a chapter's pages through its package: a cache folder for streaming, or a temp folder the importer takes as one comic.
enum ExternalChapterDownload {
    /// The queue id: a source has no download address, so the package, source index and chapter key stand in.
    static func id(pkg: String, source: Int, chapter: ExternalChapter) -> String { "external:\(pkg):\(source):\(chapter.url)" }

    /// Folder below the caches directory that the reader streams into.
    static func cacheKey(pkg: String, source: Int, chapter: ExternalChapter) -> String {
        "external/" + SHA256.hash(data: Data("\(pkg)\n\(source)\n\(chapter.url)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Asks the source for the page list and saves it. When the saved list held other pages (the chapter was uploaded
    /// again, not just given new image tokens), the pages streamed from it are cleared: they are kept by index.
    static func sourcePages(pkg: String, source: Int, chapter: ExternalChapter) async throws -> [ExternalPage] {
        let pages: [ExternalPage]
        do {
            pages = try await ExternalSources.adapter(pkg).pages(source: source, chapter: chapter)
        } catch {
            let failure = ExternalSourceError.of(error)
            if failure.isOffline { throw failure }
            throw error
        }
        guard !pages.isEmpty else { throw ExternalSourceError(message: "This chapter has no pages.") }
        if let saved = ExternalOfflineCache.pages(pkg: pkg, source: source, chapter: chapter), !saved.isEmpty,
           !StreamedPageList.samePages(saved.map(\.compared), pages.map(\.compared)) {
            clearStreamedPages(pkg: pkg, source: source, chapter: chapter)
        }
        ExternalOfflineCache.savePages(pages, pkg: pkg, source: source, chapter: chapter)
        return pages
    }

    /// The pages the reader streamed into Caches for this chapter.
    static func clearStreamedPages(pkg: String, source: Int, chapter: ExternalChapter) {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(cacheKey(pkg: pkg, source: source, chapter: chapter), isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
    }

    /// Writes every page as p0001.jpg, p0002.png… into a folder named `title` (what the importer calls the comic) and returns it.
    /// `title` must be a safe path component (`DownloadItem.stem(of:)`), and is checked again here.
    // shortcut: the temp folder is left for the system to purge, like the queue's server downloads.
    /// `progress` hears (pages saved, page count) once the page list is in and after every page.
    static func fetch(
        pkg: String, source: Int, chapter: ExternalChapter, title: String,
        progress: @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> URL {
        guard DownloadItem.stem(of: title) == title else { throw ExternalSourceError(message: "This chapter has an unusable name.") }
        let pages = try await ExternalChapterPages.open(pkg: pkg, source: source, chapter: chapter)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("external-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(title, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        progress(0, pages.count)
        for number in 0..<pages.count {
            try Task.checkCancellation()
            let data = try await pages.image(at: number)
            guard let ext = ImageHeader.fileExtension(of: data) else {
                throw ExternalSourceError(message: "Page \(number + 1) isn't an image.", detail: "The source answered with something else, such as a bot check page.")
            }
            try data.write(to: folder.appendingPathComponent(String(format: "p%04d.", number + 1) + ext), options: .atomic)
            progress(number + 1, pages.count)
        }
        return folder
    }
}

extension ExternalPage {
    var compared: StreamedPageList.Page { StreamedPageList.Page(page: url, image: image_url) }
}

/// A chapter's page list for the reader and the download queue. The saved list comes first, so a chapter opened before
/// needs no request for it. Image links in a saved list can expire, so the first image that fails asks the source for
/// the list again, once, and that page is tried again from the new list. The reader keeps the page count it opened
/// with, so a list that now holds other pages ends the reading with a message to open the chapter again.
actor ExternalChapterPages {
    nonisolated let pkg: String
    nonisolated let source: Int
    nonisolated let chapter: ExternalChapter
    /// The page count the list opened with.
    nonisolated let count: Int
    private var pages: [ExternalPage]
    /// The list came from the source during this opening, so a failing image is not a stale list.
    private var checked: Bool
    /// The request for a fresh list, shared by pages that fail while it runs.
    private var checking: Task<[ExternalPage], Error>?
    /// The fresh list held other pages, so no page may be taken from it for this opening.
    private var otherPages = false

    private init(pkg: String, source: Int, chapter: ExternalChapter, pages: [ExternalPage], checked: Bool) {
        self.pkg = pkg
        self.source = source
        self.chapter = chapter
        self.pages = pages
        self.checked = checked
        count = pages.count
    }

    /// The saved list when there is one; otherwise the source's, which is then saved.
    static func open(pkg: String, source: Int, chapter: ExternalChapter) async throws -> ExternalChapterPages {
        let saved = await Task.detached(priority: .userInitiated) {
            ExternalOfflineCache.pages(pkg: pkg, source: source, chapter: chapter)
        }.value
        if let saved, !saved.isEmpty {
            return ExternalChapterPages(pkg: pkg, source: source, chapter: chapter, pages: saved, checked: false)
        }
        let fresh = try await ExternalChapterDownload.sourcePages(pkg: pkg, source: source, chapter: chapter)
        return ExternalChapterPages(pkg: pkg, source: source, chapter: chapter, pages: fresh, checked: true)
    }

    /// The bytes of the 0-based page, fetched the way the source wants them.
    func image(at index: Int) async throws -> Data {
        let adapter = await ExternalSources.adapter(pkg)
        do {
            return try await adapter.image(source: source, page: try page(at: index))
        } catch {
            guard !checked, Self.mayBeStale(error) else { throw error }
            try await checkList()
            return try await adapter.image(source: source, page: try page(at: index))
        }
    }

    private static let changed = ExternalSourceError(message: "This chapter changed on the source. Close it and open it again.")

    private func page(at index: Int) throws -> ExternalPage {
        guard pages.indices.contains(index) else { throw Self.changed }
        return pages[index]
    }

    /// A failure a fresh list could fix: not a cancel, no connection, or a bot check, which a new list would meet too.
    private static func mayBeStale(_ error: Error) -> Bool {
        guard LoadFailure.reason(error) != nil else { return false }
        let failure = ExternalSourceError.of(error)
        return !failure.isOffline && failure.checkURL == nil
    }

    /// Asks the source for the list once per opening. The same pages with new links carry on; other pages (already
    /// cleared from the cache by `sourcePages`) can't, because the reader's page count is fixed.
    private func checkList() async throws {
        if checked {
            if otherPages { throw Self.changed }
            return
        }
        let (pkg, source, chapter) = (self.pkg, self.source, self.chapter)
        let task = checking ?? Task { try await ExternalChapterDownload.sourcePages(pkg: pkg, source: source, chapter: chapter) }
        checking = task
        let fresh: [ExternalPage]
        do {
            fresh = try await task.value
        } catch {
            checking = nil
            throw error
        }
        checking = nil
        if checked { // another page's failure got here first
            if otherPages { throw Self.changed }
            return
        }
        checked = true
        otherPages = !StreamedPageList.samePages(pages.map(\.compared), fresh.map(\.compared))
        pages = fresh
        if otherPages { throw Self.changed }
    }
}
