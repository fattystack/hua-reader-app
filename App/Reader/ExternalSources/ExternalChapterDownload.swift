import CryptoKit
import Foundation
import ReaderCore

/// Fetches a chapter's pages through its package: a cache folder for streaming, or a staging folder the importer takes as one comic.
enum ExternalChapterDownload {
    /// The queue id: a source has no download address, so the package, source index and chapter key stand in.
    static func id(pkg: String, source: Int, chapter: ExternalChapter) -> String { "external:\(pkg):\(source):\(chapter.url)" }

    /// Folder below the caches directory that the reader streams into.
    static func cacheKey(pkg: String, source: Int, chapter: ExternalChapter) -> String {
        "external/" + SHA256.hash(data: Data("\(pkg)\n\(source)\n\(chapter.url)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func pages(pkg: String, source: Int, chapter: ExternalChapter) async throws -> [ExternalPage] {
        let pages = try await ExternalSources.adapter(pkg).pages(source: source, chapter: chapter)
        guard !pages.isEmpty else { throw ExternalSourceError(message: "This chapter has no pages.") }
        return pages
    }

    /// Writes every page as p0001.jpg, p0002.png… into `staging/title` (what the importer calls the comic) and returns that folder.
    /// `title` must be a safe path component (`DownloadItem.stem(of:)`), and is checked again here.
    static func fetch(pkg: String, source: Int, chapter: ExternalChapter, title: String, staging: URL) async throws -> URL {
        guard DownloadItem.stem(of: title) == title else { throw ExternalSourceError(message: "This chapter has an unusable name.") }
        let pages = try await pages(pkg: pkg, source: source, chapter: chapter)
        let adapter = await ExternalSources.adapter(pkg)
        let folder = staging.appendingPathComponent(title, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Every request first, so all the transfers reach the background session while the app is still running.
        var requests: [URLRequest?] = []
        for page in pages {
            try Task.checkCancellation()
            requests.append(await adapter.imageRequest(source: source, page: page))
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (number, page) in pages.enumerated() {
                let request = requests[number]
                let part = staging.appendingPathComponent("parts/\(number)")
                group.addTask {
                    let name = String(format: "p%04d.", number + 1)
                    if let request, let response = try? await BackgroundDownloads.shared.download(request, to: part),
                       (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
                       let ext = (try? Data(contentsOf: part, options: .mappedIfSafe)).flatMap(ImageHeader.fileExtension(of:)) {
                        try FileManager.default.moveItem(at: part, to: folder.appendingPathComponent(name + ext))
                        return
                    }
                    // Not a plain image (an error status, a bot check page): the source fetches it itself.
                    try Task.checkCancellation()
                    let data = try await adapter.image(source: source, page: page)
                    guard let ext = ImageHeader.fileExtension(of: data) else {
                        throw ExternalSourceError(message: "Page \(number + 1) isn't an image.", detail: "The source answered with something else, such as a bot check page.")
                    }
                    try data.write(to: folder.appendingPathComponent(name + ext), options: .atomic)
                }
            }
            try await group.waitForAll()
        }
        return folder
    }
}
