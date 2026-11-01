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

    /// The source's page list, saved for later. Offline, the list saved last time stands in, so a chapter
    /// streamed before reopens from the pages the reader kept in Caches.
    static func pages(pkg: String, source: Int, chapter: ExternalChapter) async throws -> [ExternalPage] {
        let pages: [ExternalPage]
        do {
            pages = try await ExternalSources.adapter(pkg).pages(source: source, chapter: chapter)
        } catch {
            let failure = ExternalSourceError.of(error)
            if failure.isOffline, let saved = ExternalOfflineCache.pages(pkg: pkg, source: source, chapter: chapter), !saved.isEmpty {
                return saved
            }
            if failure.isOffline { throw failure }
            throw error
        }
        guard !pages.isEmpty else { throw ExternalSourceError(message: "This chapter has no pages.") }
        ExternalOfflineCache.savePages(pages, pkg: pkg, source: source, chapter: chapter)
        return pages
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
        let pages = try await pages(pkg: pkg, source: source, chapter: chapter)
        let adapter = await ExternalSources.adapter(pkg)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("external-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(title, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        progress(0, pages.count)
        for (number, page) in pages.enumerated() {
            try Task.checkCancellation()
            let data = try await adapter.image(source: source, page: page)
            guard let ext = ImageHeader.fileExtension(of: data) else {
                throw ExternalSourceError(message: "Page \(number + 1) isn't an image.", detail: "The source answered with something else, such as a bot check page.")
            }
            try data.write(to: folder.appendingPathComponent(String(format: "p%04d.", number + 1) + ext), options: .atomic)
            progress(number + 1, pages.count)
        }
        return folder
    }
}
