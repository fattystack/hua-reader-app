import Foundation
import PDFKit
import ReaderCore
import UIKit

struct StagedFile: Sendable {
    var originalName: String
    var url: URL
    var isFolder = false
    /// Set when the file was refused before copying (for example too large). `url` is then not a real file.
    var rejection: String?
}

struct BuiltComic: Sendable {
    var id: UUID
    var title: String
    /// Pages of a comic, or chapters of a novel.
    var pageCount: Int
    var coverFileName: String
    var sourceRaw: String
    var modeRaw: String
    /// `ContentType.stored`: "" for manga, "novel" for an EPUB.
    var contentTypeRaw = ""
}

struct ImportEvent: Sendable {
    var title: String
    var done: Int
    var total: Int
    var item: Int
    var itemCount: Int
}

struct ImportBatch: Sendable {
    var comics: [BuiltComic]
    var errors: [String]
}

enum ImportFailure: LocalizedError {
    case copyFailed(String)
    case tooLarge
    case corruptPDF
    case noImagesInFolder
    case corruptImage(String)

    var errorDescription: String? {
        switch self {
        case .copyFailed(let name): "Couldn't copy \(name)."
        case .tooLarge: "Too large to import (2 GB limit)."
        case .noImagesInFolder: "No images found in this folder."
        case .corruptPDF: "The PDF is corrupt, password protected, or has no pages."
        case .corruptImage(let name): "\(name) is corrupt or isn't a readable image."
        }
    }
}

/// Copies picked files into the sandbox, then streams each archive entry to its own page file.
/// Entry paths are never used as destination paths. Each comic is built in a staging folder
/// next to the copied file and moved into the library only when complete.
enum ComicImporter {
    // shortcut: one flat 2 GB cap per file or folder (same as the archive limit), raise it if real libraries need more.
    nonisolated static let maxImportBytes: Int64 = 2 * 1024 * 1024 * 1024
    /// Smallest long side of a rendered PDF page, in pixels; larger screens render at their own size.
    nonisolated static let pdfPageLongSide: CGFloat = 2000

    nonisolated static func stage(_ urls: [URL], inbox: URL) throws -> [StagedFile] {
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        var staged: [StagedFile] = []
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let originalName = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            let isFolder = values?.isDirectory ?? false
            let ext = isFolder ? "" : sanitizedExtension(originalName)
            let storedName = ext.isEmpty ? UUID().uuidString : "\(UUID().uuidString).\(ext)"
            let destination = inbox.appendingPathComponent(storedName)
            let size = isFolder ? DiskUsage.bytes(at: url, stoppingAbove: maxImportBytes) : Int64(values?.fileSize ?? 0)
            if size > maxImportBytes {
                let message = "\(originalName): \(ImportFailure.tooLarge.localizedDescription)"
                staged.append(StagedFile(originalName: originalName, url: destination, rejection: message))
                continue
            }
            do {
                try copyIntoInbox(from: url, to: destination, inbox: inbox, displayName: originalName)
                staged.append(StagedFile(originalName: originalName, url: destination, isFolder: isFolder))
            } catch {
                try? FileManager.default.removeItem(at: destination)
                let message = "\(originalName): \(error.localizedDescription)"
                staged.append(StagedFile(originalName: originalName, url: destination, rejection: message))
            }
        }
        return staged
    }

    /// `novels` allows EPUB files (More > Labs); otherwise they are refused like any other unsupported type.
    nonisolated static func build(
        staged: [StagedFile],
        libraryRoot: URL,
        fallbackDate: String,
        pdfLongSide: CGFloat,
        novels: Bool = false,
        progress: @escaping @Sendable (ImportEvent) -> Void
    ) -> ImportBatch {
        var comics: [BuiltComic] = []
        var errors = staged.compactMap(\.rejection)
        let ready = staged.filter { $0.rejection == nil }
        // Archives, PDFs, EPUBs and folders are one comic each. Loose images together are one comic.
        var singles: [StagedFile] = []
        var images: [StagedFile] = []
        for file in ready {
            if file.isFolder { singles.append(file); continue }
            switch PageList.kind(forFileName: file.originalName, epub: novels) {
            case .archive, .pdf, .epub: singles.append(file)
            case .image: images.append(file)
            case .unsupported(let message): errors.append(message)
            }
        }

        let itemCount = singles.count + (images.isEmpty ? 0 : 1)
        var item = 0
        for file in singles {
            item += 1
            let title = file.isFolder ? file.originalName : PageList.stripExtension(file.originalName)
            progress(ImportEvent(title: title, done: 0, total: 0, item: item, itemCount: itemCount))
            let report: @Sendable (Int, Int) -> Void = { [item] done, total in
                progress(ImportEvent(title: title, done: done, total: total, item: item, itemCount: itemCount))
            }
            do {
                let comic: BuiltComic
                let kind = PageList.kind(forFileName: file.originalName, epub: novels)
                if file.isFolder {
                    comic = try importFolder(file, title: title, libraryRoot: libraryRoot, progress: report)
                } else if kind == .pdf {
                    comic = try importPDF(file, title: title, longSide: pdfLongSide, libraryRoot: libraryRoot, progress: report)
                } else if kind == .epub {
                    comic = try importEPUB(file, title: title, libraryRoot: libraryRoot, progress: report)
                } else {
                    comic = try importArchive(file, title: title, libraryRoot: libraryRoot, progress: report)
                }
                comics.append(comic)
            } catch {
                errors.append("\(file.originalName): \(error.localizedDescription)")
            }
        }

        if !images.isEmpty {
            item += 1
            let names = images.map(\.originalName).sorted { naturalCompare($0, $1) < 0 }
            let title = PageList.title(forImageNames: names, fallback: "Images \(fallbackDate)")
            progress(ImportEvent(title: title, done: 0, total: images.count, item: item, itemCount: itemCount))
            do {
                let sorted = images.sorted { naturalCompare($0.originalName, $1.originalName) < 0 }
                let comic = try importImages(sorted, title: title, libraryRoot: libraryRoot) { done, total in
                    progress(ImportEvent(title: title, done: done, total: total, item: item, itemCount: itemCount))
                }
                comics.append(comic)
            } catch {
                errors.append("Images: \(error.localizedDescription)")
            }
        }
        for file in ready {
            try? FileManager.default.removeItem(at: file.url)
        }
        return ImportBatch(comics: comics, errors: errors)
    }

    /// Fresh folder next to the copied source. Moved into the library by `finish`.
    private nonisolated static func stagingDirectory(near url: URL, id: UUID) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("build-\(id.uuidString)", isDirectory: true)
    }

    private nonisolated static func importFolder(
        _ folder: StagedFile,
        title: String,
        libraryRoot: URL,
        progress: @escaping (Int, Int) -> Void
    ) throws -> BuiltComic {
        let root = folder.url.standardizedFileURL
        var relative: [String] = []
        if let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let url as URL in walker {
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                relative.append(String(url.standardizedFileURL.path.dropFirst(root.path.count + 1)))
            }
        }
        let files = PageList.orderedPagePaths(relative).map {
            StagedFile(originalName: $0, url: root.appendingPathComponent($0))
        }
        if files.isEmpty { throw ImportFailure.noImagesInFolder }
        return try importImages(files, title: title, libraryRoot: libraryRoot, progress: progress)
    }

    private nonisolated static func importPDF(
        _ file: StagedFile,
        title: String,
        longSide: CGFloat,
        libraryRoot: URL,
        progress: (Int, Int) -> Void
    ) throws -> BuiltComic {
        let id = UUID()
        let directory = stagingDirectory(near: file.url, id: id)
        do {
            guard let document = PDFDocument(url: file.url), !document.isLocked, document.pageCount > 0 else {
                throw ImportFailure.corruptPDF
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var stored: [StoredPage] = []
            for index in 0..<document.pageCount {
                try autoreleasepool {
                    guard let page = document.page(at: index), let image = render(page, longSide: longSide),
                        let data = image.jpegData(compressionQuality: 0.95)
                    else { throw ImportFailure.corruptPDF }
                    let name = PageList.storedPageFileName(index: index, originalName: "page.jpg")
                    try data.write(to: directory.appendingPathComponent(name))
                    stored.append(StoredPage(file: name, width: Int(image.size.width), height: Int(image.size.height)))
                }
                progress(index + 1, document.pageCount)
            }
            return try finish(
                id: id, title: title, source: "pdf", pages: stored, directory: directory, libraryRoot: libraryRoot
            )
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    /// White page, scaled so the longest side is `longSide` pixels.
    private nonisolated static func render(_ page: PDFPage, longSide: CGFloat) -> UIImage? {
        let box = page.bounds(for: .cropBox)
        let rotated = page.rotation % 180 != 0
        let width = rotated ? box.height : box.width
        let height = rotated ? box.width : box.height
        guard width > 1, height > 1 else { return nil }
        let scale = longSide / max(width, height)
        let size = CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let cg = context.cgContext
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: scale, y: -scale)
            page.draw(with: .cropBox, to: cg)
        }
    }

    private nonisolated static func importArchive(
        _ file: StagedFile,
        title: String,
        libraryRoot: URL,
        progress: (Int, Int) -> Void
    ) throws -> BuiltComic {
        let id = UUID()
        let directory = stagingDirectory(near: file.url, id: id)
        do {
            let entries = try ComicArchive.listPages(at: file.url)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var names: [String] = []
            var destinations: [URL] = []
            names.reserveCapacity(entries.count)
            destinations.reserveCapacity(entries.count)
            for (index, entry) in entries.enumerated() {
                let name = PageList.storedPageFileName(index: index, originalName: entry.path)
                guard let destination = pageDestination(directory: directory, name: name) else {
                    throw ComicArchiveError.extractionFailed(entry.path)
                }
                names.append(name)
                destinations.append(destination)
            }
            try ComicArchive.extract(pages: entries, from: file.url, to: destinations)
            // A tagged CBZ says whether it is manga, a webtoon or a comic; the reading mode starts from that.
            let hints = ComicInfo.hints(inArchiveAt: file.url)
            var stored: [StoredPage] = []
            stored.reserveCapacity(entries.count)
            for (index, name) in names.enumerated() {
                let size = measured(destinations[index])
                stored.append(StoredPage(file: name, width: size.width, height: size.height))
                progress(index + 1, entries.count)
            }
            return try finish(
                id: id, title: title, source: "cbz", pages: stored, directory: directory, libraryRoot: libraryRoot,
                hints: hints
            )
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    /// A novel is kept as its EPUB plus `novel.json`; the reader serves chapters out of the archive. The cover is
    /// the book's own cover image, or a plain generated one when the book has none.
    private nonisolated static func importEPUB(
        _ file: StagedFile,
        title: String,
        libraryRoot: URL,
        progress: (Int, Int) -> Void
    ) throws -> BuiltComic {
        let id = UUID()
        let directory = stagingDirectory(near: file.url, id: id)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let (book, coverData) = try readBook(file.url)
            progress(1, 3)
            let manifest = NovelManifest(
                title: book.package.title.isEmpty ? title : book.package.title, author: book.package.author,
                language: book.package.language, chapters: book.chapters
            )
            try manifest.encode().write(to: directory.appendingPathComponent(NovelManifest.fileName), options: .atomic)
            try FileManager.default.moveItem(at: file.url, to: directory.appendingPathComponent(NovelManifest.bookFileName))
            progress(2, 3)
            var cover: String?
            if let coverData, let coverPath = book.package.coverPath {
                let ext = PageList.fileExtension(coverPath)
                let source = directory.appendingPathComponent("cover-source." + (PageList.imageExtensions.contains(ext) ? ext : "img"))
                try coverData.write(to: source)
                cover = PageDecoder.writeCover(from: source, to: directory)
                try? FileManager.default.removeItem(at: source)
            }
            if cover == nil { cover = NovelCover.write(title: manifest.title, author: manifest.author, to: directory) }
            guard let cover else { throw ImportFailure.corruptImage("cover") }
            try FileManager.default.createDirectory(at: libraryRoot, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: directory, to: LibraryFiles.directory(id: id, root: libraryRoot))
            progress(3, 3)
            return BuiltComic(
                id: id, title: title, pageCount: book.chapters.count, coverFileName: cover, sourceRaw: "epub",
                modeRaw: ReadingMode.ltr.rawValue, contentTypeRaw: ContentType.novel.stored
            )
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    /// Reads the package and the cover image before the file moves; the archive closes when this returns.
    private nonisolated static func readBook(_ url: URL) throws -> (EPUBBook, Data?) {
        let archive = try EPUBArchive(url: url)
        let book = try archive.book()
        let cover = book.package.coverPath.flatMap { try? archive.data(at: $0) }
        return (book, cover)
    }

    private nonisolated static func importImages(
        _ files: [StagedFile],
        title: String,
        libraryRoot: URL,
        progress: (Int, Int) -> Void
    ) throws -> BuiltComic {
        let id = UUID()
        let directory = stagingDirectory(near: files.first?.url ?? libraryRoot, id: id)
        do {
            let total = files.reduce(Int64(0)) { sum, file in
                sum + Int64((try? file.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
            if total > maxImportBytes { throw ImportFailure.tooLarge }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var stored: [StoredPage] = []
            for (index, file) in files.enumerated() {
                let name = PageList.storedPageFileName(index: index, originalName: file.originalName)
                guard let destination = pageDestination(directory: directory, name: name) else {
                    throw ImportFailure.copyFailed(file.originalName)
                }
                try FileManager.default.copyItem(at: file.url, to: destination)
                let size = measured(destination)
                stored.append(StoredPage(file: name, width: size.width, height: size.height))
                progress(index + 1, files.count)
            }
            return try finish(
                id: id, title: title, source: "images", pages: stored, directory: directory, libraryRoot: libraryRoot
            )
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    private nonisolated static func finish(
        id: UUID,
        title: String,
        source: String,
        pages: [StoredPage],
        directory: URL,
        libraryRoot: URL,
        hints: SeriesReadingHints = .none
    ) throws -> BuiltComic {
        guard let first = pages.first, let firstURL = pageDestination(directory: directory, name: first.file) else {
            throw ComicArchiveError.noImages
        }
        let data = try ComicManifest(pages: pages).encode()
        try data.write(to: directory.appendingPathComponent("manifest.json"), options: .atomic)
        guard let cover = PageDecoder.writeCover(from: firstURL, to: directory) else {
            throw ImportFailure.corruptImage(PageList.fileName(first.file))
        }
        // Last step: the comic appears in the library whole or not at all.
        try FileManager.default.createDirectory(at: libraryRoot, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: directory, to: LibraryFiles.directory(id: id, root: libraryRoot))
        let mode = ReadingMode.forNewImport(
            preference: UserDefaults.standard.string(forKey: ReadingMode.defaultPreferenceKey),
            pages: pages.map(\.pixelSize),
            hints: hints
        )
        return BuiltComic(
            id: id,
            title: title,
            pageCount: pages.count,
            coverFileName: cover,
            sourceRaw: source,
            modeRaw: mode.rawValue
        )
    }

    private nonisolated static func measured(_ url: URL) -> PixelSize {
        ImageHeader.pixelSize(at: url) ?? PageDecoder.pixelSize(at: url) ?? PixelSize(width: 1000, height: 1500)
    }

    private nonisolated static func pageDestination(directory: URL, name: String) -> URL? {
        guard LibraryFiles.isSafeFileName(name) else { return nil }
        let destination = directory.appendingPathComponent(name, isDirectory: false)
        guard isDirectChild(destination, of: directory) else { return nil }
        return destination
    }

    /// True when `destination` sits directly inside `directory`.
    /// Resolves symlinks on both sides instead of comparing `standardizedFileURL` paths:
    /// on device, standardizing strips `/private` only from paths that already exist, so a
    /// not-yet-created destination under an existing folder would look like it lives elsewhere.
    nonisolated static func isDirectChild(_ destination: URL, of directory: URL) -> Bool {
        let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath().path
        let root = directory.resolvingSymlinksInPath().path
        return parent == root
    }

    private nonisolated static func sanitizedExtension(_ name: String) -> String {
        let ext = PageList.fileExtension(name)
        let allowed = PageList.imageExtensions
            .union(PageList.archiveExtensions)
            .union(["pdf", "cbr", "rar", "cb7", "7z", PageList.epubExtension])
        guard allowed.contains(ext) else { return "" }
        return ext
    }

    private nonisolated static func copyIntoInbox(from url: URL, to destination: URL, inbox: URL, displayName: String) throws {
        guard isDirectChild(destination, of: inbox) else {
            throw ImportFailure.copyFailed(displayName)
        }
        var coordinationError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            do {
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.copyItem(at: readURL, to: destination)
            } catch {
                copyError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
    }
}
