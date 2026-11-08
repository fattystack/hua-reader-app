import Foundation
import ZIPFoundation

public struct BackupComic: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var pageCount: Int
    public var coverFileName: String
    public var sourceRaw: String
    public var addedAt: Date
    public var lastReadAt: Date?
    public var lastPage: Int
    public var modeRaw: String
    public var categoryID: String?
    /// Optional so backups written before bookmarks existed still decode.
    public var bookmarks: [Int]?
    /// "onHold" when the series this file belongs to was marked On Hold. Optional so older backups still decode.
    public var seriesStatusRaw: String?
    /// "novel" for an EPUB; nil or empty for manga. Optional so older backups still decode.
    public var contentTypeRaw: String?
    /// How far into its last chapter a novel is, 0...1. Nil for manga and older backups.
    public var lastProgression: Double?

    public init(
        id: String, title: String, pageCount: Int, coverFileName: String, sourceRaw: String,
        addedAt: Date, lastReadAt: Date?, lastPage: Int, modeRaw: String, categoryID: String?,
        bookmarks: [Int]? = nil, seriesStatusRaw: String? = nil, contentTypeRaw: String? = nil, lastProgression: Double? = nil
    ) {
        self.contentTypeRaw = contentTypeRaw
        self.lastProgression = lastProgression
        self.seriesStatusRaw = seriesStatusRaw
        self.bookmarks = bookmarks
        self.id = id
        self.title = title
        self.pageCount = pageCount
        self.coverFileName = coverFileName
        self.sourceRaw = sourceRaw
        self.addedAt = addedAt
        self.lastReadAt = lastReadAt
        self.lastPage = lastPage
        self.modeRaw = modeRaw
        self.categoryID = categoryID
    }
}

public struct BackupCategory: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var createdAt: Date

    public init(id: String, name: String, createdAt: Date) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

/// Preferences worth keeping. Restore applies a value only when the device has none set.
public struct BackupSettings: Codable, Equatable, Sendable {
    public var appearance: String?
    public var hapticsEnabled: Bool?
    public var defaultReadingMode: String?

    public init(appearance: String? = nil, hapticsEnabled: Bool? = nil, defaultReadingMode: String? = nil) {
        self.appearance = appearance
        self.hapticsEnabled = hapticsEnabled
        self.defaultReadingMode = defaultReadingMode
    }
}

public struct Backup: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let maxComics = 100_000
    public static let maxCategories = 10_000
    public static let maxTextLength = 2_000

    public var version: Int
    public var createdAt: Date
    public var categories: [BackupCategory]
    public var comics: [BackupComic]
    public var settings: BackupSettings
    /// Optional so backups written before saved series existed still decode.
    public var savedSeries: [BackupSavedSeries]?
    public var externalRepos: [BackupExternalRepo]?

    public init(
        version: Int = Backup.currentVersion, createdAt: Date = .now,
        categories: [BackupCategory], comics: [BackupComic], settings: BackupSettings,
        savedSeries: [BackupSavedSeries]? = nil, externalRepos: [BackupExternalRepo]? = nil
    ) {
        self.externalRepos = externalRepos
        self.savedSeries = savedSeries
        self.version = version
        self.createdAt = createdAt
        self.categories = categories
        self.comics = comics
        self.settings = settings
    }

    static func canonicalID(_ raw: String) -> String? { UUID(uuidString: raw)?.uuidString }

    /// Only a single path component, never a separator or a dot name.
    public static func isSafeFileName(_ file: String) -> Bool {
        !file.isEmpty && file != "." && file != ".." && !file.contains("/") && !file.contains("\\")
    }

    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    /// Decodes and validates untrusted data.
    public static func decode(_ data: Data) throws -> Backup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var backup: Backup
        do { backup = try decoder.decode(Backup.self, from: data) } catch { throw BackupError.invalid }
        guard backup.version == currentVersion else { throw BackupError.unsupportedVersion(backup.version) }
        try backup.validate()  // also normalises ids
        return backup
    }

    /// Validates, and rewrites every id to canonical uppercase so lookups and duplicate checks agree.
    mutating func validate() throws {
        guard comics.count <= Self.maxComics, (savedSeries ?? []).count <= Self.maxComics, categories.count <= Self.maxCategories else { throw BackupError.invalid }
        let text = [settings.appearance, settings.defaultReadingMode].compactMap { $0 }
            + categories.flatMap { [$0.id, $0.name] }
            + comics.flatMap { [$0.id, $0.title, $0.coverFileName, $0.sourceRaw, $0.modeRaw, $0.categoryID ?? "", $0.seriesStatusRaw ?? "", $0.contentTypeRaw ?? ""] }
        guard text.allSatisfy({ $0.count <= Self.maxTextLength }) else { throw BackupError.invalid }
        guard (externalRepos ?? []).count <= Self.maxCategories,
              (externalRepos ?? []).allSatisfy({ [$0.url, $0.name, $0.website, $0.fingerprint, $0.kind ?? ""].allSatisfy { $0.count <= Self.maxTextLength } })
        else { throw BackupError.invalid }
        for i in (savedSeries ?? []).indices {
            let item = savedSeries![i]
            guard let id = Self.canonicalID(item.serverID), item.title.count <= Self.maxTextLength,
                  item.seriesID.count <= Self.maxTextLength, (item.thumbnailURL ?? "").count <= Self.maxTextLength,
                  (item.statusRaw ?? "").count <= Self.maxTextLength,
                  item.lastChapter >= 0, item.chapterCount >= 0 else { throw BackupError.invalid }
            savedSeries![i].serverID = id
        }
        for i in comics.indices {
            guard let id = Self.canonicalID(comics[i].id), Self.isSafeFileName(comics[i].coverFileName),
                  comics[i].pageCount >= 0, comics[i].lastPage >= 0,
                  (comics[i].bookmarks ?? []).allSatisfy({ $0 >= 0 }),
                  (comics[i].lastProgression ?? 0).isFinite else { throw BackupError.invalid }
            comics[i].id = id
            comics[i].categoryID = comics[i].categoryID.map { Self.canonicalID($0) ?? $0 }
        }
        for i in categories.indices {
            guard let id = Self.canonicalID(categories[i].id) else { throw BackupError.invalid }
            categories[i].id = id
        }
        guard Set(comics.map(\.id)).count == comics.count,
              Set(categories.map(\.id)).count == categories.count else { throw BackupError.invalid }
    }

    public enum RestoreAction: Equatable, Sendable {
        /// Page files are not on this device.
        case skip
        case create
        case updateProgress
        /// The device already has equal or newer progress.
        case keep
    }

    /// Merge rule: never replace what is on the device, except to move reading progress forward.
    public static func action(for comic: BackupComic, existingLastReadAt: Date??, hasPageFiles: Bool) -> RestoreAction {
        guard hasPageFiles else { return .skip }
        guard let existing = existingLastReadAt else { return .create }
        guard let incoming = comic.lastReadAt else { return .keep }
        return existing.map { incoming > $0 } ?? true ? .updateProgress : .keep
    }
}

public enum BackupError: Error, Equatable, Sendable {
    case invalid
    case unsupportedVersion(Int)
    case tooLarge
}

extension BackupError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalid: "This isn’t a valid Reader backup."
        case .unsupportedVersion(let v): "This backup uses version \(v), which this version of Reader can’t read."
        case .tooLarge: "This backup is too large to restore."
        }
    }
}

/// A `.huabk` is a ZIP holding `backup.json` and `covers/<comic id>`. Backups made before the renames end in `.mangobk` or
/// `.mrbackup` and are the same file.
public enum BackupArchive {
    public static let maxJSONBytes: UInt64 = 32 * 1024 * 1024
    public static let maxCoverBytes: UInt64 = 20 * 1024 * 1024
    public static let maxTotalBytes: UInt64 = 1024 * 1024 * 1024

    /// `covers` maps comic id to its cover file. A missing cover file is left out.
    public static func write(
        _ backup: Backup, covers: [String: URL], to url: URL,
        progress: (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) throws {
        try? FileManager.default.removeItem(at: url)
        let archive = try Archive(url: url, accessMode: .create)
        let json = try backup.encode()
        try archive.addEntry(with: "backup.json", type: .file, uncompressedSize: Int64(json.count), compressionMethod: .deflate) { position, size in
            json.subdata(in: Int(position)..<Int(position) + size)
        }
        let present = backup.comics.compactMap { comic in covers[comic.id].map { (comic.id, $0) } }
        for (index, entry) in present.enumerated() {
            try archive.addEntry(with: "covers/\(entry.0)", fileURL: entry.1, compressionMethod: .none)
            progress(index + 1, present.count)
        }
    }

    /// Reads and validates an untrusted archive. Covers land in `coverDirectory` named by comic id.
    public static func read(
        from url: URL, coversInto coverDirectory: URL, maxTotalBytes: UInt64 = BackupArchive.maxTotalBytes,
        progress: (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) throws -> Backup {
        let archive: Archive
        do { archive = try Archive(url: url, accessMode: .read) } catch { throw BackupError.invalid }
        guard let manifest = archive["backup.json"], manifest.type == .file,
              manifest.uncompressedSize <= maxJSONBytes else { throw BackupError.invalid }
        var json = Data()
        try extract(manifest, from: archive, limit: maxJSONBytes) { json.append($0) }
        let backup = try Backup.decode(json)

        let wanted = Set(backup.comics.map(\.id))
        var covers: [(id: String, entry: Entry)] = []
        var seenIDs = Set<String>()
        for entry in archive where entry.type == .file && entry.path.hasPrefix("covers/") {
            // Repeated entries for one cover are ignored; only the first counts.
            guard let id = Backup.canonicalID(String(entry.path.dropFirst(7))), wanted.contains(id),
                  seenIDs.insert(id).inserted else { continue }
            covers.append((id, entry))
        }
        try FileManager.default.createDirectory(at: coverDirectory, withIntermediateDirectories: true)
        var total: UInt64 = 0
        for (index, cover) in covers.enumerated() {
            guard cover.entry.uncompressedSize <= maxCoverBytes else { throw BackupError.tooLarge }
            // Name comes from a validated comic id, never from the archive entry.
            let handle = try openForWriting(coverDirectory.appendingPathComponent(cover.id))
            defer { try? handle.close() }
            // Count the bytes really written, not the size the header claims.
            total += try extract(cover.entry, from: archive, limit: min(maxCoverBytes, maxTotalBytes - total)) {
                try handle.write(contentsOf: $0)
            }
            progress(index + 1, covers.count)
        }
        return backup
    }

    private static func openForWriting(_ url: URL) throws -> FileHandle {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return try FileHandle(forWritingTo: url)
    }

    /// Streams an entry, stopping at `limit` actual bytes whatever the header claimed.
    @discardableResult
    private static func extract(_ entry: Entry, from archive: Archive, limit: UInt64, _ sink: (Data) throws -> Void) throws -> UInt64 {
        var seen: UInt64 = 0
        var exceeded = false
        var sinkError: Error?
        do {
            _ = try archive.extract(entry) { chunk in
                guard !exceeded, sinkError == nil else { return }
                seen += UInt64(chunk.count)
                if seen > limit { exceeded = true; return }
                do { try sink(chunk) } catch { sinkError = error }
            }
        } catch { throw BackupError.invalid }
        if let sinkError { throw sinkError }
        if exceeded { throw BackupError.tooLarge }
        return seen
    }
}

extension BackupArchive {
    /// The folder Create backup saves into, inside Reader's own folder in Files (iCloud Drive or On My iPhone).
    public static let folderName = "Backups"

    /// The extension Create backup gives its files.
    public static let fileExtension = "huabk"
    /// The extensions backups had before `fileExtension`, newest first. Restore still opens them through the imported
    /// `com.fattystack.mangoreader.backup` type in the app's Info.plist; keep the two lists the same.
    public static let legacyFileExtensions = ["mangobk", "mrbackup"]

    /// "Reader 2026-11-05.huabk" for the day of `date`, then "Reader 2026-11-05 2.huabk" and on while `isTaken`
    /// says a name is used, so a second backup on the same day never replaces the first. Gregorian whatever the device
    /// calendar, so a Japanese or Buddhist calendar doesn't put an era year in the name; the day is still the local one.
    /// `prefix` and `fileExtension` name other files saved beside backups, such as an LNReader export.
    public static func fileName(
        for date: Date, prefix: String = "Reader", fileExtension: String = BackupArchive.fileExtension,
        calendar: Calendar = Calendar(identifier: .gregorian), isTaken: (String) -> Bool
    ) -> String {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        func padded(_ value: Int?, _ width: Int) -> String {
            let digits = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        let stamp = "\(padded(day.year, 4))-\(padded(day.month, 2))-\(padded(day.day, 2))"
        var number = 1
        while true {
            let name = number == 1 ? "\(prefix) \(stamp).\(fileExtension)" : "\(prefix) \(stamp) \(number).\(fileExtension)"
            if !isTaken(name) { return name }
            number += 1
        }
    }
}
