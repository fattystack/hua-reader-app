import Foundation
import ZIPFoundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// The ComicInfo.xml fields that say how a book is read. ComicInfo is the metadata file ComicRack, Komga, Kavita,
/// Mylar and most taggers write into a CBZ.
public enum ComicInfo {
    /// A ComicInfo.xml is a few kilobytes; anything past this is not one worth reading.
    public static let maxBytes: UInt64 = 1024 * 1024

    /// Reading hints from a ComicInfo.xml document. `<Manga>YesAndRightToLeft</Manga>` states the direction; `Yes`
    /// only says it is manga, so it counts as a genre. Malformed or foreign XML gives no hints.
    public static func hints(from data: Data) -> SeriesReadingHints {
        guard let root = XMLNode.parse(data), root.name == "ComicInfo" else { return .none }
        func field(_ name: String) -> String? {
            let value = root.children.first { $0.name == name }?.allText.trimmingCharacters(in: .whitespacesAndNewlines)
            return value?.isEmpty == false ? value : nil
        }
        var hints = SeriesReadingHints()
        switch field("Manga")?.lowercased() {
        case "yesandrighttoleft": hints.declared = .rtl
        case "yes": hints.genres.append("Manga")
        default: break
        }
        for name in ["Genre", "Tags", "Format"] {
            if let list = field(name) { hints.genres += SeriesReadingHints.genres(from: list) }
        }
        hints.language = field("LanguageISO")
        return hints
    }

    /// The hints of the ComicInfo.xml inside a CBZ, the one nearest the root when there are several. No file, an
    /// unreadable archive, or one larger than `maxBytes` (as stored or as it comes out) gives no hints.
    /// The entry is only read into memory, never written out, so its path does not matter.
    public static func hints(inArchiveAt url: URL) -> SeriesReadingHints {
        guard let archive = try? Archive(url: url, accessMode: .read) else { return .none }
        let candidates = archive.filter { entry in
            entry.type == .file
                && entry.path.split(separator: "/").last?.lowercased() == "comicinfo.xml"
                && !entry.path.hasPrefix("__MACOSX/")
        }
        guard let entry = candidates.min(by: { depth($0.path) < depth($1.path) }),
              UInt64(entry.uncompressedSize) <= maxBytes else { return .none }
        var data = Data()
        do {
            // Throwing stops the inflate: a crafted header can claim a small entry that inflates to gigabytes.
            _ = try archive.extract(entry) { chunk in
                if UInt64(data.count + chunk.count) > maxBytes { throw TooLarge() }
                data.append(chunk)
            }
        } catch {
            return .none
        }
        return hints(from: data)
    }

    private struct TooLarge: Error {}

    private static func depth(_ path: String) -> Int { path.split(separator: "/").count }
}
