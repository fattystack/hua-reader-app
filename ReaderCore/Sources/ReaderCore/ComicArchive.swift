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

        let ordered = pages.sorted { naturalCompare($0.path, $1.path) < 0 }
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
            total = sum
            do {
                _ = try archive.extract(match, to: destinations[offset])
            } catch {
                throw ComicArchiveError.extractionFailed(page.path)
            }
        }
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
