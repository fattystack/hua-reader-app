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
}

extension ComicArchiveError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unreadable:
            "Not a ZIP/CBZ file (no central directory found)."
        case .noImages:
            "No images found in this archive."
        case .missingEntry(let path):
            "Missing archive entry \(path)."
        case .extractionFailed(let path):
            "Couldn't read \(path)."
        }
    }
}

/// CBZ / ZIP reading. Listing uses the central directory only. Extracting one
/// page streams inflated bytes to `destination` and never joins the entry's
/// path onto a directory, so names such as `../../secret.jpg` cannot escape.
public enum ComicArchive {
    public static func listPages(at url: URL) throws -> [ArchivePage] {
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
        return ordered
    }

    public static func extract(page: ArchivePage, from archiveURL: URL, to destination: URL) throws {
        let archive: Archive
        do {
            archive = try Archive(url: archiveURL, accessMode: .read)
        } catch {
            throw ComicArchiveError.unreadable
        }

        var index = 0
        var match: Entry?
        for entry in archive {
            if index == page.entryIndex {
                match = entry
                break
            }
            index += 1
        }
        guard let match else { throw ComicArchiveError.missingEntry(page.path) }
        // Symlinks are not page data. Refusing them also refuses a link that
        // would otherwise be written outside the comic folder.
        guard match.type == .file else { throw ComicArchiveError.extractionFailed(page.path) }

        do {
            _ = try archive.extract(match, to: destination)
        } catch {
            throw ComicArchiveError.extractionFailed(page.path)
        }
    }
}
