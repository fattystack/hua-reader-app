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

    public init(
        id: String, title: String, pageCount: Int, coverFileName: String, sourceRaw: String,
        addedAt: Date, lastReadAt: Date?, lastPage: Int, modeRaw: String, categoryID: String?
    ) {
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

    public init(
        version: Int = Backup.currentVersion, createdAt: Date = .now,
        categories: [BackupCategory], comics: [BackupComic], settings: BackupSettings
    ) {
        self.version = version
        self.createdAt = createdAt
        self.categories = categories
        self.comics = comics
        self.settings = settings
    }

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
        let backup: Backup
        do { backup = try decoder.decode(Backup.self, from: data) } catch { throw BackupError.invalid }
        guard backup.version == currentVersion else { throw BackupError.unsupportedVersion(backup.version) }
        try backup.validate()
        return backup
    }

    func validate() throws {
        guard comics.count <= Self.maxComics, categories.count <= Self.maxCategories else { throw BackupError.invalid }
        let text = [settings.appearance, settings.defaultReadingMode].compactMap { $0 }
            + categories.flatMap { [$0.id, $0.name] }
            + comics.flatMap { [$0.id, $0.title, $0.coverFileName, $0.sourceRaw, $0.modeRaw, $0.categoryID ?? ""] }
        guard text.allSatisfy({ $0.count <= Self.maxTextLength }) else { throw BackupError.invalid }
        guard Set(comics.map(\.id)).count == comics.count else { throw BackupError.invalid }
        for comic in comics {
            guard UUID(uuidString: comic.id) != nil, Self.isSafeFileName(comic.coverFileName),
                  comic.pageCount >= 0, comic.lastPage >= 0 else { throw BackupError.invalid }
        }
        guard categories.allSatisfy({ UUID(uuidString: $0.id) != nil }) else { throw BackupError.invalid }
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

/// `.mrbackup` is a ZIP holding `backup.json` and `covers/<comic id>`.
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
        from url: URL, coversInto coverDirectory: URL,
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
        let covers = archive.filter { entry in
            entry.type == .file && entry.path.hasPrefix("covers/") && wanted.contains(String(entry.path.dropFirst(7)))
        }
        try FileManager.default.createDirectory(at: coverDirectory, withIntermediateDirectories: true)
        var total: UInt64 = 0
        for (index, entry) in covers.enumerated() {
            total += entry.uncompressedSize
            guard entry.uncompressedSize <= maxCoverBytes, total <= maxTotalBytes else { throw BackupError.tooLarge }
            // Name comes from a validated comic id, never from the archive entry.
            let id = String(entry.path.dropFirst(7))
            let handle = try openForWriting(coverDirectory.appendingPathComponent(id))
            defer { try? handle.close() }
            try extract(entry, from: archive, limit: maxCoverBytes) { try? handle.write(contentsOf: $0) }
            progress(index + 1, covers.count)
        }
        return backup
    }

    private static func openForWriting(_ url: URL) throws -> FileHandle {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return try FileHandle(forWritingTo: url)
    }

    /// Streams an entry, stopping at `limit` actual bytes whatever the header claimed.
    private static func extract(_ entry: Entry, from archive: Archive, limit: UInt64, _ sink: (Data) -> Void) throws {
        var seen: UInt64 = 0
        var exceeded = false
        do {
            _ = try archive.extract(entry) { chunk in
                seen += UInt64(chunk.count)
                if seen > limit { exceeded = true } else { sink(chunk) }
            }
        } catch { throw BackupError.invalid }
        if exceeded { throw BackupError.tooLarge }
    }
}
