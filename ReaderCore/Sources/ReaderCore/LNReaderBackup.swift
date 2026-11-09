import Foundation
import ZIPFoundation

/// An LNReader backup (`lnreader_backup_<date>.zip`): a ZIP of JSON files. `Version.json` names the format and which
/// sections are in it, `NovelAndChapters/<id>.json` is one novel with its chapters, `Category.json` lists the categories
/// with the ids of their novels, and `Plugins.json` the installed plugins. Covers, downloaded chapters and plugin code
/// come as nested ZIPs, which are not read. LNReader 2.0 wrote the same JSON files with an older `Version.json`.
/// Only what Reader keeps for a novel from a plugin is read: the library, categories, and where reading got to.
public struct LNReaderBackup: Equatable, Sendable {
    public struct LastRead: Equatable, Sendable {
        public var chapterTitle: String
        /// 1-based place in the novel's chapter list.
        public var position: Int
        /// How far into the chapter reading got, 0...1.
        public var progression: Double
        public var at: Date

        public init(chapterTitle: String, position: Int, progression: Double, at: Date) {
            self.chapterTitle = chapterTitle
            self.position = position
            self.progression = progression
            self.at = at
        }
    }

    public struct Novel: Equatable, Sendable {
        /// LNReader's own database id, which `Category.novelIDs` refers to.
        public var id: Int64
        public var pluginID: String
        public var path: String
        public var name: String
        /// A web or data link; a cover LNReader saved on the device is not kept, since its file is not in the backup.
        public var cover: String?
        public var summary: String?
        public var author: String?
        public var artist: String?
        /// Comma separated, as plugins give it.
        public var genres: String?
        public var status: String?
        public var inLibrary: Bool
        /// A file imported into LNReader rather than a novel from a plugin.
        public var isLocal: Bool
        public var chapterCount: Int
        public var lastRead: LastRead?
    }

    public struct Category: Equatable, Sendable {
        public var id: Int64
        public var name: String
        public var sort: Int
        public var novelIDs: [Int64]
    }

    /// 2 for LNReader 2.1 and later, 1 for older backups.
    public var formatVersion: Int
    public var novels: [Novel]
    public var categories: [Category]
    /// Plugin names by id, from `Plugins.json`, so a novel whose plugin isn't installed can be named.
    public var pluginNames: [String: String]

    /// LNReader's Default and Local categories. Neither is a category of the reader's own.
    static let builtInCategoryIDs: Set<Int64> = [1, 2]
    static let localPluginID = "local"
}

public enum LNReaderBackupError: Error, Equatable, Sendable {
    case invalid
    case tooLarge
}

extension LNReaderBackupError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalid: "This isn’t an LNReader backup. Pick the .zip LNReader saves under More › Backup."
        case .tooLarge: "This LNReader backup is too large to import."
        }
    }
}

// MARK: - Reading

extension LNReaderBackup {
    static let versionFile = "Version.json"
    static let categoryFile = "Category.json"
    static let pluginsFile = "Plugins.json"
    static let novelFolder = "NovelAndChapters"

    public static let maxEntries = 500_000
    public static let maxNovels = 100_000
    public static let maxCategories = 10_000
    public static let maxChaptersPerNovel = 200_000
    /// One JSON file. A novel with ten thousand chapters comes to a few megabytes.
    public static let maxFileBytes: UInt64 = 64 << 20
    /// All the JSON read from one backup.
    public static let maxTotalBytes: UInt64 = 1 << 30
    static let maxTextLength = 20_000

    /// Reads an untrusted backup. Nothing is written to disk: each JSON file is read into memory, within the limits
    /// above, and the nested ZIPs are skipped. `timeZone` is the one LNReader wrote its read times in (it stores the
    /// device's local time); the device's own unless a test says otherwise.
    public static func read(
        from url: URL, timeZone: TimeZone = .current, maxTotalBytes: UInt64 = LNReaderBackup.maxTotalBytes
    ) throws -> LNReaderBackup {
        let archive: Archive
        do { archive = try Archive(url: url, accessMode: .read) } catch { throw LNReaderBackupError.invalid }
        var versionEntry: Entry?
        var categoryEntry: Entry?
        var pluginsEntry: Entry?
        var novelEntries: [Entry] = []
        var count = 0
        for entry in archive {
            count += 1
            guard count <= maxEntries else { throw LNReaderBackupError.tooLarge }
            guard entry.type == .file, let place = place(of: entry.path) else { continue }
            switch place {
            case .version: versionEntry = versionEntry ?? entry
            case .categories: categoryEntry = categoryEntry ?? entry
            case .plugins: pluginsEntry = pluginsEntry ?? entry
            case .novel:
                guard novelEntries.count < maxNovels else { throw LNReaderBackupError.tooLarge }
                novelEntries.append(entry)
            }
        }
        guard versionEntry != nil || categoryEntry != nil || !novelEntries.isEmpty else { throw LNReaderBackupError.invalid }

        var budget = maxTotalBytes
        func json(_ entry: Entry) throws -> Data {
            let data = try extract(entry, from: archive, limit: min(maxFileBytes, budget))
            budget -= UInt64(data.count)
            return data
        }
        let decoder = JSONDecoder()
        var backup = LNReaderBackup(formatVersion: 1, novels: [], categories: [], pluginNames: [:])
        // A file too large stops the import (`json` throws); a file that isn't the JSON expected is passed over.
        if let versionEntry {
            let data = try json(versionEntry)
            if let version = try? decoder.decode(RawVersion.self, from: data) { backup.formatVersion = version.formatVersion == 2 ? 2 : 1 }
        }
        let dates = ReadTimeParser(timeZone: timeZone)
        // Novels are sorted by their file name, so a backup always imports in the same order.
        var seenIDs = Set<Int64>()
        for entry in novelEntries.sorted(by: { $0.path < $1.path }) {
            let data = try json(entry)
            // One damaged novel doesn't stop the rest, as in LNReader's own restore.
            guard let raw = try? decoder.decode(RawNovel.self, from: data) else { continue }
            guard raw.chapters.count <= maxChaptersPerNovel else { throw LNReaderBackupError.tooLarge }
            guard let novel = raw.novel(dates: dates), seenIDs.insert(novel.id).inserted else { continue }
            backup.novels.append(novel)
        }
        if let categoryEntry {
            let data = try json(categoryEntry)
            if let raw = try? decoder.decode([Lenient<RawCategory>].self, from: data) {
                backup.categories = raw.compactMap(\.value).prefix(maxCategories).map {
                    Category(id: $0.id, name: $0.name, sort: $0.sort, novelIDs: $0.novelIds)
                }
            }
        }
        if let pluginsEntry {
            let data = try json(pluginsEntry)
            if let raw = try? decoder.decode([Lenient<RawPlugin>].self, from: data) {
                for plugin in raw.compactMap(\.value) where backup.pluginNames[plugin.id] == nil { backup.pluginNames[plugin.id] = plugin.name }
            }
        }
        return backup
    }

    enum Place: Equatable { case version, categories, plugins, novel }

    /// Which of the backup's files an entry is. LNReader zips its files at the top of the archive; one folder above
    /// them is accepted too, for a backup someone unzipped and zipped again.
    static func place(of path: String) -> Place? {
        var parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty, !parts.contains(".."), !path.hasPrefix("/") else { return nil }
        if parts.count >= 2, parts[0] != novelFolder { parts.removeFirst() }
        switch parts.count {
        case 1:
            switch parts[0] {
            case versionFile: return .version
            case categoryFile: return .categories
            case pluginsFile: return .plugins
            default: return nil
            }
        case 2:
            guard parts[0] == novelFolder, parts[1].lowercased().hasSuffix(".json"), !parts[1].hasPrefix(".") else { return nil }
            return .novel
        default:
            return nil
        }
    }

    /// Streams an entry, stopping at `limit` actual bytes whatever the header claimed.
    private static func extract(_ entry: Entry, from archive: Archive, limit: UInt64) throws -> Data {
        guard entry.uncompressedSize <= limit else { throw LNReaderBackupError.tooLarge }
        var data = Data()
        var exceeded = false
        do {
            _ = try archive.extract(entry, skipCRC32: false) { chunk in
                guard !exceeded else { return }
                if UInt64(data.count + chunk.count) > limit { exceeded = true; return }
                data.append(chunk)
            }
        } catch {
            throw LNReaderBackupError.invalid
        }
        if exceeded { throw LNReaderBackupError.tooLarge }
        return data
    }

    static func clipped(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text.count > maxTextLength ? String(text.prefix(maxTextLength)) : text
    }

    /// A cover Reader can load: a web link or an inline image. LNReader's own saved covers are paths on its device.
    static func webCover(_ text: String?) -> String? {
        guard let text = clipped(text) else { return nil }
        let lowered = text.lowercased()
        return lowered.hasPrefix("https://") || lowered.hasPrefix("http://") || lowered.hasPrefix("data:image/") ? text : nil
    }
}

/// LNReader stores a read time as SQLite's `datetime('now', 'localtime')`, "2024-05-01 21:14:03". ISO 8601 is read too.
struct ReadTimeParser {
    private let formatters: [DateFormatter]

    init(timeZone: TimeZone) {
        formatters = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX", "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd HH:mm"].map {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = timeZone
            formatter.dateFormat = $0
            return formatter
        }
    }

    func date(_ text: String?) -> Date? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty, text.count <= 64 else { return nil }
        for formatter in formatters {
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}

// MARK: - Raw JSON

/// Decodes to nil instead of failing, so one bad row in a list doesn't lose the others.
private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

private struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// LNReader 2.0 wrote its rows straight from SQLite, with 0 and 1 for booleans and numbers where 2.1 has strings.
/// These read a field whichever way it was written, and give nil for anything else.
private extension KeyedDecodingContainer where Key == AnyKey {
    func string(_ key: String) -> String? {
        let key = AnyKey(key)
        if let value = try? decodeIfPresent(String.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Int64.self, forKey: key) { return String(value) }
        if let value = try? decodeIfPresent(Double.self, forKey: key), value.isFinite { return String(value) }
        return nil
    }

    func int(_ key: String) -> Int64? {
        let key = AnyKey(key)
        if let value = try? decodeIfPresent(Int64.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Double.self, forKey: key), value.isFinite, abs(value) < 9e15 { return Int64(value) }
        if let value = try? decodeIfPresent(String.self, forKey: key) { return Int64(value.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    func double(_ key: String) -> Double? {
        let key = AnyKey(key)
        if let value = try? decodeIfPresent(Double.self, forKey: key), value.isFinite { return value }
        if let value = try? decodeIfPresent(String.self, forKey: key), let number = Double(value), number.isFinite { return number }
        return nil
    }

    func bool(_ key: String) -> Bool? {
        let key = AnyKey(key)
        if let value = try? decodeIfPresent(Bool.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Int64.self, forKey: key) { return value != 0 }
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            switch value.lowercased() {
            case "true", "1": return true
            case "false", "0": return false
            default: return nil
            }
        }
        return nil
    }
}

private struct RawVersion: Decodable {
    let formatVersion: Int64?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        formatVersion = container.int("formatVersion")
    }
}

private struct RawChapter: Decodable {
    let path: String
    let name: String
    let readTime: String?
    let unread: Bool
    let page: Int
    let position: Int64?
    let progress: Double?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        path = container.string("path") ?? ""
        name = LNReaderBackup.clipped(container.string("name")) ?? ""
        readTime = container.string("readTime")
        unread = container.bool("unread") ?? true
        page = container.string("page").flatMap { Int($0) } ?? 1
        position = container.int("position")
        progress = container.double("progress")
    }
}

private struct RawNovel: Decodable {
    let id: Int64?
    let pluginID: String
    let path: String
    let name: String
    let cover: String?
    let summary: String?
    let author: String?
    let artist: String?
    let genres: String?
    let status: String?
    let inLibrary: Bool
    let isLocal: Bool
    let chapters: [RawChapter]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        id = container.int("id")
        pluginID = container.string("pluginId") ?? ""
        path = container.string("path") ?? ""
        name = LNReaderBackup.clipped(container.string("name")) ?? ""
        cover = container.string("cover")
        summary = container.string("summary")
        author = container.string("author")
        artist = container.string("artist")
        genres = container.string("genres")
        status = container.string("status")
        inLibrary = container.bool("inLibrary") ?? false
        isLocal = container.bool("isLocal") ?? false
        chapters = ((try? container.decodeIfPresent([Lenient<RawChapter>].self, forKey: AnyKey("chapters"))) ?? []).compactMap(\.value)
    }

    func novel(dates: ReadTimeParser) -> LNReaderBackup.Novel? {
        guard let id, !path.isEmpty, path.count <= 4096, !pluginID.isEmpty else { return nil }
        let listed = chapters.filter { !$0.path.isEmpty }
        return LNReaderBackup.Novel(
            id: id, pluginID: pluginID, path: path, name: name.isEmpty ? path : name, cover: LNReaderBackup.webCover(cover),
            summary: LNReaderBackup.clipped(summary), author: LNReaderBackup.clipped(author), artist: LNReaderBackup.clipped(artist),
            genres: LNReaderBackup.clipped(genres), status: LNReaderBackup.clipped(status), inLibrary: inLibrary,
            isLocal: isLocal || pluginID == LNReaderBackup.localPluginID, chapterCount: listed.count,
            lastRead: Self.lastRead(listed, dates: dates)
        )
    }

    /// The chapter read last, by its read time, and its place in the list as the plugin orders it: by page of the
    /// list, then by position on it.
    static func lastRead(_ chapters: [RawChapter], dates: ReadTimeParser) -> LNReaderBackup.LastRead? {
        let ordered = chapters.enumerated().sorted { lhs, rhs in
            let left = (lhs.element.page, lhs.element.position ?? Int64(lhs.offset), lhs.offset)
            let right = (rhs.element.page, rhs.element.position ?? Int64(rhs.offset), rhs.offset)
            return left < right
        }.map(\.element)
        var latest: (index: Int, at: Date)?
        for (index, chapter) in ordered.enumerated() {
            guard let at = dates.date(chapter.readTime) else { continue }
            if latest.map({ at >= $0.at }) ?? true { latest = (index, at) }
        }
        guard let latest else { return nil }
        let chapter = ordered[latest.index]
        // LNReader keeps progress as a percentage, and marks a chapter read once it's finished.
        let progression = chapter.unread ? min(max((chapter.progress ?? 0) / 100, 0), 1) : 1
        return LNReaderBackup.LastRead(
            chapterTitle: chapter.name.isEmpty ? chapter.path : chapter.name, position: latest.index + 1,
            progression: progression, at: latest.at
        )
    }
}

private struct RawCategory: Decodable {
    let id: Int64
    let name: String
    let sort: Int
    let novelIds: [Int64]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        guard let id = container.int("id") else { throw LNReaderBackupError.invalid }
        self.id = id
        name = LNReaderBackup.clipped(container.string("name"))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        sort = Int(clamping: container.int("sort") ?? id)
        let ids = (try? container.decodeIfPresent([Lenient<Int64>].self, forKey: AnyKey("novelIds"))) ?? []
        novelIds = ids.compactMap(\.value)
    }
}

private struct RawPlugin: Decodable {
    let id: String
    let name: String

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        guard let id = container.string("id"), let name = LNReaderBackup.clipped(container.string("name")) else {
            throw LNReaderBackupError.invalid
        }
        self.id = id
        self.name = name
    }
}

// MARK: - What an import adds

/// A novel from the backup, reduced to what Reader keeps for a novel from a plugin.
public struct LNReaderImportItem: Equatable, Sendable {
    public var pluginID: String
    public var path: String
    public var name: String
    public var cover: String?
    public var inLibrary: Bool
    /// The first of the novel's categories in the backup's order: Reader files a series under one.
    public var categoryName: String?
    /// The novel is in more categories than that one.
    public var hasMoreCategories: Bool
    public var chapterCount: Int
    public var lastRead: LNReaderBackup.LastRead?
}

extension LNReaderBackup {
    /// Library novels, plus novels outside the library that were read, which History keeps. Local novels are left out:
    /// their files aren't in the backup's data. Each novel once.
    public func importItems() -> [LNReaderImportItem] {
        let filed = categories
            .filter { !Self.builtInCategoryIDs.contains($0.id) && !$0.name.isEmpty && !LNReaderExport.isOwnCategoryName($0.name) }
            .sorted { ($0.sort, $0.id) < ($1.sort, $1.id) }
        var names: [Int64: [String]] = [:]
        for category in filed {
            for id in Set(category.novelIDs) { names[id, default: []].append(category.name) }
        }
        var seen = Set<String>()
        var items: [LNReaderImportItem] = []
        for novel in novels where !novel.isLocal && NovelPluginRepo.isValidID(novel.pluginID) {
            guard novel.inLibrary || novel.lastRead != nil else { continue }
            guard seen.insert(novel.pluginID + "\n" + novel.path).inserted else { continue }
            let categoryNames = novel.inLibrary ? names[novel.id] ?? [] : []
            items.append(LNReaderImportItem(
                pluginID: novel.pluginID, path: novel.path, name: novel.name, cover: novel.cover, inLibrary: novel.inLibrary,
                categoryName: categoryNames.first, hasMoreCategories: Set(categoryNames).count > 1,
                chapterCount: novel.chapterCount, lastRead: novel.lastRead
            ))
        }
        return items
    }

    /// Library novels that are files imported into LNReader, which an import leaves out.
    public var localNovelCount: Int { novels.filter { $0.isLocal && $0.inLibrary }.count }

    /// The plugin's name as the backup gives it, or its id.
    public func pluginName(_ id: String) -> String { pluginNames[id] ?? id }
}

/// What an LNReader import did, as the alert words it.
public struct LNReaderImportSummary: Equatable, Sendable {
    /// Put in the Library.
    public var added = 0
    /// Already here, and the backup had newer progress.
    public var updated = 0
    /// Not in the backup's library but read, so kept for History.
    public var history = 0
    /// Already here with nothing newer in the backup.
    public var unchanged = 0
    /// Added novels that were in more than one category; Reader keeps one.
    public var moreCategories = 0
    /// Library novels that are files imported into LNReader.
    public var local = 0
    /// Library novels whose plugin isn't installed, by plugin name.
    public var missing: [String: Int] = [:]
    /// Plugins the import installed for its novels, by name.
    public var installed: [String] = []
    /// Plugins a repository lists for the novels that couldn't be installed, by name.
    public var notInstalled: [String] = []
    /// Novel plugin repositories that couldn't be read while looking for the novels' plugins.
    public var unreachableRepos = 0
    /// Plugins the novels need that no repository read lists, by plugin name. Empty when the import didn't say.
    public var notListed: [String] = []

    public init() {}

    public var text: String {
        var lines: [String] = []
        if !installed.isEmpty {
            let count = installed.count == 1 ? "1 novel source" : "\(installed.count) novel sources"
            lines.append("Installed \(count) for this backup: \(Self.list(installed)).")
        }
        lines.append(added > 0 ? "Added \(Self.novels(added)) to the Library." : "No novels were added to the Library.")
        if updated > 0 { lines.append("Brought reading progress forward on \(Self.novels(updated)).") }
        if unchanged > 0 { lines.append("\(Self.novels(unchanged).capitalizedFirst) already here had nothing newer.") }
        if history > 0 { lines.append("Kept reading history for \(Self.novels(history)) outside the Library.") }
        if moreCategories > 0 {
            lines.append("Reader keeps one category per series, so \(Self.novels(moreCategories)) went into the first of theirs.")
        }
        if local > 0 {
            lines.append("\(Self.novels(local).capitalizedFirst) imported into LNReader as files \(local == 1 ? "was" : "were") left out: their files aren’t in the backup.")
        }
        let missingCount = missing.values.reduce(0, +)
        if missingCount > 0 {
            let sorted = missing.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            var names = sorted.prefix(6).map { "\($0.key) (\($0.value))" }
            if sorted.count > 6 { names.append("\(sorted.count - 6) more") }
            lines.append(
                "\(Self.novels(missingCount).capitalizedFirst) \(missingCount == 1 ? "needs" : "need") a novel source that isn’t installed: \(names.joined(separator: ", ")). "
                    + advice
            )
        }
        return lines.joined(separator: " ")
    }

    /// Why sources are still missing, each reason that applies, then what to do about it.
    private var advice: String {
        let again = "then import the backup again to add them."
        // Some weren't found in any repository read: all of them when nothing failed to install and the import
        // didn't say which were found.
        let unfound = !notListed.isEmpty || notInstalled.isEmpty
        let which = notListed.isEmpty ? "those sources" : Self.list(notListed)
        var reasons: [String] = []
        if !notInstalled.isEmpty { reasons.append("Couldn’t install \(Self.list(notInstalled)).") }
        if unfound {
            if unreachableRepos > 0 {
                let repos = unreachableRepos == 1 ? "1 repository" : "\(unreachableRepos) repositories"
                reasons.append("Couldn’t reach \(repos) to look for \(which).")
            } else {
                reasons.append("No novel repository added here lists \(which).")
            }
        }
        let fix: String
        switch (notInstalled.isEmpty, unfound && unreachableRepos == 0) {
        case (true, true): fix = "Add one that does under Browse › Extensions, \(again)"
        case (true, false): fix = "Check your connection, \(again)"
        case (false, false): fix = "Check your connection and repositories under Browse › Extensions, \(again)"
        case (false, true): fix = "Check your connection, and add a repository that lists the rest under Browse › Extensions, \(again)"
        }
        return (reasons + [fix]).joined(separator: " ")
    }

    /// Up to six names, then how many more.
    private static func list(_ names: [String]) -> String {
        var shown = Array(names.prefix(6))
        if names.count > 6 { shown.append("\(names.count - 6) more") }
        return shown.joined(separator: ", ")
    }

    private static func novels(_ count: Int) -> String { count == 1 ? "1 novel" : "\(count) novels" }
}

// MARK: - Writing a backup LNReader restores

/// Writes Reader's novels from plugins as an LNReader backup, for LNReader 2.1 and later (More › Backup › Restore
/// backup there). Only the library section is written: no settings, plugins or downloaded chapters, so LNReader asks
/// for none of their files. LNReader installs nothing on restore and names the plugins it is missing. The restore adds
/// to the library already there (`IDBase`): a novel LNReader already has is left as it is by 2.1.3 and earlier
/// (it is the same novel by path and plugin, which their restore refuses to insert twice) and updated by later ones.
public enum LNReaderExport {
    public struct Novel: Equatable, Sendable {
        public var pluginID: String
        public var path: String
        public var name: String
        public var cover: String?
        public var summary: String?
        public var author: String?
        public var artist: String?
        public var genres: String?
        public var status: String?
        public var inLibrary: Bool
        public var categoryName: String?
        /// The chapter list as last fetched; empty when none was saved, and LNReader fetches it on the first refresh.
        public var chapters: [NovelPluginChapter]
        /// Index in `chapters` of the chapter reading got to; nil when reading hasn't started or it isn't in the list.
        public var currentChapter: Int?
        /// How far into that chapter, 0...1.
        public var progression: Double
        public var lastReadAt: Date?

        public init(
            pluginID: String, path: String, name: String, cover: String? = nil, summary: String? = nil, author: String? = nil,
            artist: String? = nil, genres: String? = nil, status: String? = nil, inLibrary: Bool, categoryName: String? = nil,
            chapters: [NovelPluginChapter] = [], currentChapter: Int? = nil, progression: Double = 0, lastReadAt: Date? = nil
        ) {
            self.pluginID = pluginID
            self.path = path
            self.name = name
            self.cover = cover
            self.summary = summary
            self.author = author
            self.artist = artist
            self.genres = genres
            self.status = status
            self.inLibrary = inLibrary
            self.categoryName = categoryName
            self.chapters = chapters
            self.currentChapter = currentChapter
            self.progression = progression
            self.lastReadAt = lastReadAt
        }
    }

    /// Every library novel also goes into a category of the export's own, "From Reader 2026-11-07 14:05:09", so some
    /// tab in LNReader always shows it. Its own category may not: LNReader's category names are unique, and 2.1.3 and
    /// earlier, restoring a category whose name is taken, skip the category but still file its novels under its id,
    /// which no tab shows. The time makes this one's name new each export. It isn't LNReader's Default either:
    /// restoring a category under Default's id replaces Default, and the user's own novels' place in it.
    /// `stamp` is the export's time as LNReader writes read times.
    static func ownCategoryName(stamp: String) -> String { ownCategoryPrefix + stamp }

    static let ownCategoryPrefix = "From Reader "

    /// A category an export made, which an import into Reader passes over: the novels in it are in the Library
    /// already, and in their own category if they had one. "From Reader faves" is the reader's own and is kept.
    static func isOwnCategoryName(_ name: String) -> Bool {
        guard name.hasPrefix(ownCategoryPrefix) else { return false }
        let stamp = Array(name.dropFirst(ownCategoryPrefix.count).utf8)
        let shape = Array("0000-00-00 00:00:00".utf8)
        guard stamp.count == shape.count else { return false }
        return zip(stamp, shape).allSatisfy { char, want in want == UInt8(ascii: "0") ? (48...57).contains(char) : char == want }
    }

    /// The ids the rows of one export start from. LNReader 2.1.3 and earlier restore a backup into their own
    /// database by id: a novel or category already there under a row's id is deleted first, with its chapters or
    /// its novels' place in it, and a category under its `sort` too. These start from the export's time: far above
    /// the ids LNReader hands out before its first restore, and after one (SQLite goes on from the largest id) still
    /// below the next export's, which is 10^5 novel and 10^6 chapter ids higher for each second later it was made.
    /// So the library already there is left alone. An export of more than 10^6 chapters runs into the range of one
    /// made a second later; only restoring both into one LNReader would notice. All stay below 2^53, the largest
    /// integer LNReader's JavaScript reads exactly.
    struct IDBase: Equatable {
        let novel: Int64
        let chapter: Int64
        let category: Int64

        init(date: Date) {
            let seconds = Int64(min(max(date.timeIntervalSince1970, 0), 4_000_000_000))
            novel = seconds * 100_000
            chapter = seconds * 1_000_000
            category = seconds * 100_000
        }
    }

    /// Writes `novels` to `url` as a ZIP. `categories` are Reader's category names in Library order. Chapters before
    /// the current one are marked read, as Reader counts a novel's progress, and the current one carries its place
    /// and read time, so it is what LNReader's History and Continue show. `date` picks the rows' ids (`IDBase`).
    public static func write(
        _ novels: [Novel], categories: [String], to url: URL, timeZone: TimeZone = .current, date: Date = .now
    ) throws {
        let base = IDBase(date: date)
        try? FileManager.default.removeItem(at: url)
        let archive = try Archive(url: url, accessMode: .create)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        func add(_ path: String, _ data: Data) throws {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }

        try add(LNReaderBackup.versionFile, encoder.encode(VersionFile()))
        try archive.addEntry(with: LNReaderBackup.novelFolder + "/", type: .directory, uncompressedSize: Int64(0)) { _, _ in Data() }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var categoryNames: [String] = []
        var categoryKeys: [String: Int] = [:]
        for name in categories {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            // LNReader's category names are unique, so two that differ only in case would become one there anyway.
            guard !trimmed.isEmpty, categoryKeys[trimmed.lowercased()] == nil else { continue }
            categoryKeys[trimmed.lowercased()] = categoryNames.count
            categoryNames.append(trimmed)
        }
        var members = [[Int64]](repeating: [], count: categoryNames.count)
        var library: [Int64] = []
        var chapterID = base.chapter
        for (index, novel) in novels.enumerated() {
            let novelID = base.novel + Int64(index + 1)
            let current = novel.currentChapter.flatMap { novel.chapters.indices.contains($0) ? $0 : nil }
            let chapters = novel.chapters.enumerated().map { offset, chapter -> ChapterRow in
                chapterID += 1
                let isCurrent = offset == current
                let finished = current.map { offset < $0 || (offset == $0 && novel.progression >= 0.999) } ?? false
                return ChapterRow(
                    id: chapterID, novelId: novelID, path: chapter.path, name: chapter.name, releaseTime: chapter.releaseTime,
                    readTime: isCurrent ? novel.lastReadAt.map(formatter.string(from:)) : nil, unread: !finished,
                    chapterNumber: chapter.chapterNumber, page: chapter.page ?? "1", position: offset,
                    progress: finished ? 100 : isCurrent ? Int((min(max(novel.progression, 0), 1) * 100).rounded()) : nil
                )
            }
            let row = NovelRow(
                id: novelID, path: novel.path, pluginId: novel.pluginID, name: novel.name, cover: novel.cover,
                summary: novel.summary, author: novel.author, artist: novel.artist, status: novel.status ?? "Unknown",
                genres: novel.genres, inLibrary: novel.inLibrary, chapters: chapters
            )
            try add("\(LNReaderBackup.novelFolder)/\(novelID).json", encoder.encode(row))
            guard novel.inLibrary else { continue }
            library.append(novelID)
            if let name = novel.categoryName?.trimmingCharacters(in: .whitespacesAndNewlines),
               let at = categoryKeys[name.lowercased()] {
                members[at].append(novelID)
            }
        }

        if !library.isEmpty {
            let own = ownCategoryName(stamp: formatter.string(from: date))
            if let at = categoryKeys[own.lowercased()] {
                members[at] = Array(Set(members[at] + library)).sorted()
            } else {
                categoryNames.append(own)
                members.append(library)
            }
        }
        let rows = categoryNames.enumerated().map { index, name in
            let id = base.category + Int64(index + 1)
            return CategoryRow(id: id, name: name, sort: id, novelIds: members[index])
        }
        try add(LNReaderBackup.categoryFile, encoder.encode(rows))
    }

    /// LNReader 2.1's manifest. `appVersion` only labels the file.
    private struct VersionFile: Encodable {
        struct Sections: Encodable {
            let library = true
            let settings = false
            let plugins = false
            let downloadedFiles = false
        }

        let appVersion = "Reader"
        let formatVersion = 2
        let sections = Sections()
    }

    /// A row of LNReader's Novel table. Only its columns go in: older LNReader writes the keys straight into SQL.
    private struct NovelRow: Encodable {
        let id: Int64
        let path: String
        let pluginId: String
        let name: String
        let cover: String?
        let summary: String?
        let author: String?
        let artist: String?
        let status: String
        let genres: String?
        let inLibrary: Bool
        let isLocal = false
        let totalPages = 0
        let chapters: [ChapterRow]

        enum CodingKeys: String, CodingKey {
            case id, path, pluginId, name, cover, summary, author, artist, status, genres, inLibrary, isLocal, totalPages, chapters
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
            try container.encode(path, forKey: .path)
            try container.encode(pluginId, forKey: .pluginId)
            try container.encode(name, forKey: .name)
            try container.encode(cover, forKey: .cover)
            try container.encode(summary, forKey: .summary)
            try container.encode(author, forKey: .author)
            try container.encode(artist, forKey: .artist)
            try container.encode(status, forKey: .status)
            try container.encode(genres, forKey: .genres)
            try container.encode(inLibrary, forKey: .inLibrary)
            try container.encode(isLocal, forKey: .isLocal)
            try container.encode(totalPages, forKey: .totalPages)
            try container.encode(chapters, forKey: .chapters)
        }
    }

    /// A row of LNReader's Chapter table.
    private struct ChapterRow: Encodable {
        let id: Int64
        let novelId: Int64
        let path: String
        let name: String
        let releaseTime: String?
        let readTime: String?
        let bookmark = false
        let unread: Bool
        let isDownloaded = false
        let updatedTime: String? = nil
        let chapterNumber: Double?
        let page: String
        let position: Int
        let progress: Int?

        enum CodingKeys: String, CodingKey {
            case id, novelId, path, name, releaseTime, readTime, bookmark, unread, isDownloaded, updatedTime, chapterNumber, page, position, progress
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
            try container.encode(novelId, forKey: .novelId)
            try container.encode(path, forKey: .path)
            try container.encode(name, forKey: .name)
            try container.encode(releaseTime, forKey: .releaseTime)
            try container.encode(readTime, forKey: .readTime)
            try container.encode(bookmark, forKey: .bookmark)
            try container.encode(unread, forKey: .unread)
            try container.encode(isDownloaded, forKey: .isDownloaded)
            try container.encode(updatedTime, forKey: .updatedTime)
            try container.encode(chapterNumber, forKey: .chapterNumber)
            try container.encode(page, forKey: .page)
            try container.encode(position, forKey: .position)
            try container.encode(progress, forKey: .progress)
        }
    }

    private struct CategoryRow: Encodable {
        let id: Int64
        let name: String
        let sort: Int64
        let novelIds: [Int64]
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
