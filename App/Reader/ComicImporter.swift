import Foundation
import ReaderCore

struct StagedFile: Sendable {
    var originalName: String
    var url: URL
}

struct BuiltComic: Sendable {
    var id: UUID
    var title: String
    var pageCount: Int
    var coverFileName: String
    var sourceRaw: String
    var modeRaw: String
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

    var errorDescription: String? {
        switch self {
        case .copyFailed(let name): "Couldn't copy \(name)."
        }
    }
}

/// Copies picked files into the sandbox, then streams each archive entry to its own page file.
/// Entry paths are never used as destination paths.
enum ComicImporter {
    nonisolated static func stage(_ urls: [URL], inbox: URL) throws -> [StagedFile] {
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        var staged: [StagedFile] = []
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let originalName = url.lastPathComponent
            let ext = sanitizedExtension(originalName)
            let storedName = ext.isEmpty ? UUID().uuidString : "\(UUID().uuidString).\(ext)"
            let destination = inbox.appendingPathComponent(storedName)
            try copyIntoInbox(from: url, to: destination, inbox: inbox, displayName: originalName)
            staged.append(StagedFile(originalName: originalName, url: destination))
        }
        return staged
    }

    nonisolated static func build(
        staged: [StagedFile],
        libraryRoot: URL,
        fallbackDate: String,
        progress: @escaping @Sendable (ImportEvent) -> Void
    ) -> ImportBatch {
        var comics: [BuiltComic] = []
        var errors: [String] = []
        let archives = staged.filter { PageList.kind(forFileName: $0.originalName) == .archive }
        let images = staged.filter { PageList.kind(forFileName: $0.originalName) == .image }
        for file in staged {
            if case .unsupported(let message) = PageList.kind(forFileName: file.originalName) {
                errors.append(message)
            }
        }

        let itemCount = archives.count + (images.isEmpty ? 0 : 1)
        var item = 0
        for archive in archives {
            item += 1
            let title = PageList.stripExtension(archive.originalName)
            progress(ImportEvent(title: title, done: 0, total: 0, item: item, itemCount: itemCount))
            do {
                let comic = try importArchive(archive, title: title, libraryRoot: libraryRoot) { done, total in
                    progress(ImportEvent(title: title, done: done, total: total, item: item, itemCount: itemCount))
                }
                comics.append(comic)
            } catch {
                errors.append("\(archive.originalName): \(error.localizedDescription)")
            }
            try? FileManager.default.removeItem(at: archive.url)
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
            for image in images {
                try? FileManager.default.removeItem(at: image.url)
            }
        } else {
            for file in staged where PageList.kind(forFileName: file.originalName) != .archive {
                try? FileManager.default.removeItem(at: file.url)
            }
        }
        return ImportBatch(comics: comics, errors: errors)
    }

    private nonisolated static func importArchive(
        _ file: StagedFile,
        title: String,
        libraryRoot: URL,
        progress: (Int, Int) -> Void
    ) throws -> BuiltComic {
        let id = UUID()
        let directory = LibraryFiles.directory(id: id, root: libraryRoot)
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
            var stored: [StoredPage] = []
            stored.reserveCapacity(entries.count)
            for (index, name) in names.enumerated() {
                let size = measured(destinations[index])
                stored.append(StoredPage(file: name, width: size.width, height: size.height))
                progress(index + 1, entries.count)
            }
            return try finish(id: id, title: title, source: "cbz", pages: stored, directory: directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    private nonisolated static func importImages(
        _ files: [StagedFile],
        title: String,
        libraryRoot: URL,
        progress: (Int, Int) -> Void
    ) throws -> BuiltComic {
        let id = UUID()
        let directory = LibraryFiles.directory(id: id, root: libraryRoot)
        do {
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
            return try finish(id: id, title: title, source: "images", pages: stored, directory: directory)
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
        directory: URL
    ) throws -> BuiltComic {
        guard let first = pages.first, let firstURL = pageDestination(directory: directory, name: first.file) else {
            throw ComicArchiveError.noImages
        }
        let data = try ComicManifest(pages: pages).encode()
        try data.write(to: directory.appendingPathComponent("manifest.json"), options: .atomic)
        let cover = PageDecoder.writeCover(from: firstURL, to: directory) ?? first.file
        let mode = ReadingMode.forNewImport(
            preference: UserDefaults.standard.string(forKey: ReadingMode.defaultPreferenceKey),
            pages: pages.map(\.pixelSize)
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
        let prefix = directory.standardizedFileURL.path + "/"
        guard destination.standardizedFileURL.path.hasPrefix(prefix) else { return nil }
        return destination
    }

    private nonisolated static func sanitizedExtension(_ name: String) -> String {
        let ext = PageList.fileExtension(name)
        let allowed = PageList.imageExtensions
            .union(PageList.archiveExtensions)
            .union(["pdf", "cbr", "rar", "cb7", "7z"])
        guard allowed.contains(ext) else { return "" }
        return ext
    }

    private nonisolated static func copyIntoInbox(from url: URL, to destination: URL, inbox: URL, displayName: String) throws {
        let prefix = inbox.standardizedFileURL.path + "/"
        guard destination.standardizedFileURL.path.hasPrefix(prefix) else {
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
