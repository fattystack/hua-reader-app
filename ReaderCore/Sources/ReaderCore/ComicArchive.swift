import Foundation
import ZIPFoundation

public struct ArchivePage: Equatable, Sendable {
    /// Index in the archive's central directory. Used so duplicate paths stay distinct.
    public var entryIndex: Int
    public var path: String
    public var compressedSize: UInt64
    public var uncompressedSize: UInt64

    public init(entryIndex: Int, path: String, compressedSize: UInt64, uncompressedSize: UInt64) {
        self.entryIndex = entryIndex
        self.path = path
        self.compressedSize = compressedSize
        self.uncompressedSize = uncompressedSize
    }
}

public enum ComicArchiveError: Error, Equatable, Sendable {
    case unreadable
    case noImages
    case missingEntry(String)
    case extractionFailed(String)
    case pageTooLarge(String)
    case archiveTooLarge
}

extension ComicArchiveError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unreadable:
            "The file is corrupt or isn't a valid ZIP/CBZ."
        case .noImages:
            "No images found in this archive."
        case .missingEntry(let path):
            "Missing archive entry \(path)."
        case .extractionFailed(let path):
            "Couldn't read \(path)."
        case .pageTooLarge(let path):
            "A page (\(PageList.fileName(path))) is too large to import."
        case .archiveTooLarge:
            "This archive is too large to import (2 GB limit)."
        }
    }
}

/// CBZ / ZIP reading. Listing uses the central directory only. Extracting opens
/// the archive once and streams each page to a caller-chosen file. Entry paths
/// are never joined onto a directory, so names such as `../../secret.jpg` cannot escape.
public enum ComicArchive {
    /// Declared uncompressed size of one page. 200 MiB.
    public static let maxUncompressedPageBytes: UInt64 = 200 * 1024 * 1024
    /// Declared uncompressed size of every page in one archive. 2 GiB.
    public static let maxUncompressedArchiveBytes: UInt64 = 2 * 1024 * 1024 * 1024

    public static func listPages(
        at url: URL,
        maxPageBytes: UInt64 = maxUncompressedPageBytes,
        maxTotalBytes: UInt64 = maxUncompressedArchiveBytes
    ) throws -> [ArchivePage] {
        let archive: Archive
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw ComicArchiveError.unreadable
        }

        var pages: [ArchivePage] = []
        var index = 0
        for entry in archive {
            if entry.type == .file, PageList.isPagePath(entry.path) {
                pages.append(
                    ArchivePage(
                        entryIndex: index,
                        path: entry.path,
                        compressedSize: entry.compressedSize,
                        uncompressedSize: entry.uncompressedSize
                    )
                )
            }
            index += 1
        }

        let ordered = naturalSort(pages, by: \.path)
        if ordered.isEmpty { throw ComicArchiveError.noImages }
        try enforceLimits(ordered, maxPageBytes: maxPageBytes, maxTotalBytes: maxTotalBytes)
        return ordered
    }

    /// Extracts every page from a single open archive, in the order given.
    /// `destinations` lines up with `pages`. The archive's own uncompressed
    /// sizes are checked again, so a caller cannot skip the cap by editing `ArchivePage`.
    public static func extract(
        pages: [ArchivePage],
        from archiveURL: URL,
        to destinations: [URL],
        maxPageBytes: UInt64 = maxUncompressedPageBytes,
        maxTotalBytes: UInt64 = maxUncompressedArchiveBytes
    ) throws {
        guard pages.count == destinations.count else {
            throw ComicArchiveError.extractionFailed(pages.first?.path ?? "")
        }
        try enforceLimits(pages, maxPageBytes: maxPageBytes, maxTotalBytes: maxTotalBytes)

        let archive: Archive
        do {
            archive = try Archive(url: archiveURL, accessMode: .read)
        } catch {
            throw ComicArchiveError.unreadable
        }

        var offsetsByIndex: [Int: Int] = [:]
        for (offset, page) in pages.enumerated() {
            offsetsByIndex[page.entryIndex] = offset
        }
        var matches = [Entry?](repeating: nil, count: pages.count)
        var index = 0
        for entry in archive {
            if let offset = offsetsByIndex[index] {
                matches[offset] = entry
            }
            index += 1
        }

        var total: UInt64 = 0
        for (offset, page) in pages.enumerated() {
            guard let match = matches[offset] else { throw ComicArchiveError.missingEntry(page.path) }
            // Symlinks are not page data. Refusing them also refuses a link that
            // would otherwise be written outside the comic folder.
            guard match.type == .file else { throw ComicArchiveError.extractionFailed(page.path) }
            let actual = UInt64(match.uncompressedSize)
            if actual > maxPageBytes { throw ComicArchiveError.pageTooLarge(page.path) }
            let (sum, overflow) = total.addingReportingOverflow(actual)
            if overflow || sum > maxTotalBytes { throw ComicArchiveError.archiveTooLarge }
            // The sizes above are what the archive says. A crafted one can claim small pages that inflate to gigabytes,
            // so the bytes that actually come out are counted against the same limits as they are written.
            let budget = min(maxPageBytes, maxTotalBytes - total)
            let written: UInt64
            do {
                written = try write(match, of: archive, to: destinations[offset], limit: budget)
            } catch is LimitExceeded {
                // A budget below the page limit was cut by what the archive as a whole may still take.
                throw budget < maxPageBytes ? ComicArchiveError.archiveTooLarge : ComicArchiveError.pageTooLarge(page.path)
            } catch {
                throw ComicArchiveError.extractionFailed(page.path)
            }
            total += written
        }
    }

    private struct LimitExceeded: Error {}

    /// Streams one file entry into `url`, stopping as soon as more than `limit` bytes have come out, whatever its header
    /// claimed. A file cut short is removed.
    private static func write(_ entry: Entry, of archive: Archive, to url: URL, limit: UInt64) throws -> UInt64 {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard fileManager.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        var written: UInt64 = 0
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            let checksum = try archive.extract(entry) { chunk in
                written += UInt64(chunk.count)
                if written > limit { throw LimitExceeded() }
                try handle.write(contentsOf: chunk)
            }
            // `extract` only returns the checksum, and pages are mostly stored, so nothing else notices a damaged one.
            // An entry whose checksum couldn't be read reports 0.
            if entry.checksum != 0, checksum != entry.checksum { throw CocoaError(.fileReadCorruptFile) }
        } catch {
            try? fileManager.removeItem(at: url)
            throw error
        }
        return written
    }

    static func enforceLimits(_ pages: [ArchivePage], maxPageBytes: UInt64, maxTotalBytes: UInt64) throws {
        var total: UInt64 = 0
        for page in pages {
            if page.uncompressedSize > maxPageBytes {
                throw ComicArchiveError.pageTooLarge(page.path)
            }
            let (sum, overflow) = total.addingReportingOverflow(page.uncompressedSize)
            if overflow || sum > maxTotalBytes {
                throw ComicArchiveError.archiveTooLarge
            }
            total = sum
        }
    }
}
