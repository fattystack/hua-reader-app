import Foundation

/// A Mihon or Tachiyomi backup (`.tachibk`, or `.proto.gz` from older Tachiyomi): a gzipped protobuf. Forks such as
/// TachiyomiSY and J2K write the same fields and add their own above them, which are skipped. Only what Reader can use
/// is read: the library list, categories, which chapters were read, reading history, MyAnimeList and AniList links, the
/// source names and the extension repositories. Other trackers, preferences and source settings are left out.
public struct MihonBackup: Equatable, Sendable {
    public struct Category: Equatable, Sendable {
        public var name: String
        /// Mihon files a series under its categories' `order` values, not their ids.
        public var order: Int64

        public init(name: String, order: Int64) {
            self.name = name
            self.order = order
        }
    }

    /// A source the backup names, so a series whose source isn't installed can still be reported by name.
    public struct Source: Equatable, Sendable {
        public var id: Int64
        public var name: String

        public init(id: Int64, name: String) {
            self.id = id
            self.name = name
        }
    }

    public struct Chapter: Equatable, Sendable {
        public var url: String
        public var name: String
        public var scanlator: String
        public var read: Bool
        public var bookmark: Bool
        /// 0-based page the reader was on.
        public var lastPageRead: Int
        /// Milliseconds since 1970; 0 when unknown.
        public var dateUpload: Int64
        /// Place in the source's own list, 0 first (usually the newest chapter).
        public var sourceOrder: Int

        public init(
            url: String, name: String, scanlator: String = "", read: Bool = false, bookmark: Bool = false,
            lastPageRead: Int = 0, dateUpload: Int64 = 0, sourceOrder: Int = 0
        ) {
            self.url = url
            self.name = name
            self.scanlator = scanlator
            self.read = read
            self.bookmark = bookmark
            self.lastPageRead = lastPageRead
            self.dateUpload = dateUpload
            self.sourceOrder = sourceOrder
        }
    }

    public struct History: Equatable, Sendable {
        /// The chapter's url.
        public var url: String
        public var lastRead: Date

        public init(url: String, lastRead: Date) {
            self.url = url
            self.lastRead = lastRead
        }
    }

    /// A series' entry on a tracking service, as Mihon's `BackupTracking` keeps it.
    public struct Track: Equatable, Sendable {
        /// Mihon's tracker id: 1 is MyAnimeList, 2 AniList (`TrackerManager`).
        public var syncID: Int
        /// The series' id on that service.
        public var mediaID: Int64
        public var title: String
        /// 0 when the service didn't say.
        public var totalChapters: Int

        public init(syncID: Int, mediaID: Int64, title: String = "", totalChapters: Int = 0) {
            self.syncID = syncID
            self.mediaID = mediaID
            self.title = title
            self.totalChapters = totalChapters
        }
    }

    public struct Manga: Equatable, Sendable {
        public var source: Int64
        public var url: String
        public var title: String
        public var artist: String
        public var author: String
        public var description: String
        public var genres: [String]
        /// The extension's status code (SManga): 0 unknown, 1 ongoing, 2 completed and so on.
        public var status: Int
        public var thumbnailURL: String
        public var dateAdded: Date?
        /// In the library. A backup can also hold series that are only in the reading history.
        public var favorite: Bool
        /// `Category.order` values.
        public var categories: [Int64]
        public var chapters: [Chapter]
        public var history: [History]
        public var tracking: [Track]

        public init(
            source: Int64, url: String, title: String, artist: String = "", author: String = "", description: String = "",
            genres: [String] = [], status: Int = 0, thumbnailURL: String = "", dateAdded: Date? = nil, favorite: Bool = true,
            categories: [Int64] = [], chapters: [Chapter] = [], history: [History] = [], tracking: [Track] = []
        ) {
            self.source = source
            self.url = url
            self.title = title
            self.artist = artist
            self.author = author
            self.description = description
            self.genres = genres
            self.status = status
            self.thumbnailURL = thumbnailURL
            self.dateAdded = dateAdded
            self.favorite = favorite
            self.categories = categories
            self.chapters = chapters
            self.history = history
            self.tracking = tracking
        }
    }

    /// An extension repository the backup lists. `baseURL` is the folder that holds repo.json and index.min.json.
    public struct Repo: Equatable, Sendable {
        public var baseURL: String
        public var name: String
        public var website: String
        public var fingerprint: String

        public init(baseURL: String, name: String, website: String, fingerprint: String) {
            self.baseURL = baseURL
            self.name = name
            self.website = website
            self.fingerprint = fingerprint
        }

        /// The same repository as Reader stores one: its repo.json link, which carries the signing key.
        public var external: BackupExternalRepo {
            BackupExternalRepo(
                url: MihonBackup.strippedRepoBase(baseURL) + "/repo.json", name: name, website: website,
                fingerprint: fingerprint, addedAt: .now
            )
        }
    }

    public var manga: [Manga]
    public var categories: [Category]
    public var sources: [Source]
    public var repos: [Repo]

    public init(manga: [Manga], categories: [Category] = [], sources: [Source] = [], repos: [Repo] = []) {
        self.manga = manga
        self.categories = categories
        self.sources = sources
        self.repos = repos
    }

    public static let maxManga = 100_000
    public static let maxChapters = 5_000_000
    public static let maxCategories = 10_000
    /// Longer text is cut; a url this long is not one a source made, so its series or chapter is dropped.
    public static let maxTextLength = 2_000
    public static let maxDescriptionLength = 20_000

    /// Whether `data` starts like a gzip stream, as every Mihon and Tachiyomi backup does.
    public static func looksLikeBackup(_ data: Data) -> Bool { data.starts(with: [0x1f, 0x8b]) }

    /// Reads untrusted data: gzipped (as Mihon and Tachiyomi write it) or already inflated.
    public static func decode(_ data: Data) throws -> MihonBackup {
        let raw: Data
        if looksLikeBackup(data) {
            do { raw = try ExternalRepoParser.gunzip(data) } catch { throw MihonBackupError.invalid }
        } else {
            raw = data
        }
        do { return try parse(raw) } catch let error as MihonBackupError { throw error } catch { throw MihonBackupError.invalid }
    }

    // MARK: wire format

    // Field numbers are Mihon's (eu.kanade.tachiyomi.data.backup.models), which older Tachiyomi backups share.

    static func parse(_ data: Data) throws -> MihonBackup {
        var backup = MihonBackup(manga: [])
        var chapterTotal = 0
        for (field, value) in try Protobuf.fields(data) {
            guard case .bytes(let body) = value else { continue }
            switch field {
            case 1:
                guard backup.manga.count < maxManga else { throw MihonBackupError.tooLarge }
                guard let manga = try parseManga(body) else { continue }
                chapterTotal += manga.chapters.count
                guard chapterTotal <= maxChapters else { throw MihonBackupError.tooLarge }
                backup.manga.append(manga)
            case 2:
                guard backup.categories.count < maxCategories else { throw MihonBackupError.tooLarge }
                backup.categories.append(try parseCategory(body))
            case 101:
                guard backup.sources.count < maxCategories else { throw MihonBackupError.tooLarge }
                backup.sources.append(try parseSource(body))
            case 106:
                guard backup.repos.count < maxCategories else { throw MihonBackupError.tooLarge }
                backup.repos.append(try parseRepo(body))
            default: break
            }
        }
        // An empty file, or one of some other kind, decodes to nothing at all.
        guard !backup.manga.isEmpty || !backup.categories.isEmpty || !backup.sources.isEmpty else { throw MihonBackupError.invalid }
        return backup
    }

    private static func parseManga(_ data: Data) throws -> Manga? {
        var manga = Manga(source: 0, url: "", title: "")
        var hasURL = false
        for (field, value) in try Protobuf.fields(data) {
            switch (field, value) {
            case (1, .varint(let v)): manga.source = Int64(bitPattern: v)
            case (2, .bytes(let b)): manga.url = Protobuf.string(b); hasURL = true
            case (3, .bytes(let b)): manga.title = text(b)
            case (4, .bytes(let b)): manga.artist = text(b)
            case (5, .bytes(let b)): manga.author = text(b)
            case (6, .bytes(let b)): manga.description = text(b, limit: maxDescriptionLength)
            case (7, .bytes(let b)): if manga.genres.count < 200 { manga.genres.append(text(b)) }
            case (8, .varint(let v)): manga.status = int(v)
            case (9, .bytes(let b)): manga.thumbnailURL = text(b)
            case (13, .varint(let v)): manga.dateAdded = date(v)
            case (16, .bytes(let b)): if let chapter = try parseChapter(b) { manga.chapters.append(chapter) }
            case (17, .varint(let v)): manga.categories.append(Int64(bitPattern: v))
            case (17, .bytes(let b)): manga.categories += try packed(b)  // a packed list, should a writer pack it
            case (18, .bytes(let b)): if manga.tracking.count < 50, let track = try parseTrack(b) { manga.tracking.append(track) }
            case (100, .varint(let v)): manga.favorite = v != 0
            case (102, .bytes(let b)): if let entry = try parseHistory(b, url: 0, lastRead: 1) { manga.history.append(entry) }
            case (104, .bytes(let b)): if let entry = try parseHistory(b, url: 1, lastRead: 2) { manga.history.append(entry) }
            default: break
            }
        }
        guard hasURL, !manga.url.isEmpty, manga.url.count <= maxTextLength else { return nil }
        if manga.title.isEmpty { manga.title = manga.url }
        return manga
    }

    private static func parseChapter(_ data: Data) throws -> Chapter? {
        var chapter = Chapter(url: "", name: "")
        for (field, value) in try Protobuf.fields(data) {
            switch (field, value) {
            case (1, .bytes(let b)): chapter.url = Protobuf.string(b)
            case (2, .bytes(let b)): chapter.name = text(b)
            case (3, .bytes(let b)): chapter.scanlator = text(b)
            case (4, .varint(let v)): chapter.read = v != 0
            case (5, .varint(let v)): chapter.bookmark = v != 0
            case (6, .varint(let v)): chapter.lastPageRead = max(0, int(v))
            case (8, .varint(let v)): chapter.dateUpload = Int64(bitPattern: v)
            case (10, .varint(let v)): chapter.sourceOrder = max(0, int(v))
            default: break
            }
        }
        guard !chapter.url.isEmpty, chapter.url.count <= maxTextLength else { return nil }
        return chapter
    }

    /// Only entries that name a series: a tracker id and the series' id on it. Older backups kept that id in field 3.
    private static func parseTrack(_ data: Data) throws -> Track? {
        var track = Track(syncID: 0, mediaID: 0)
        var legacyID: Int64 = 0
        for (field, value) in try Protobuf.fields(data) {
            switch (field, value) {
            case (1, .varint(let v)): track.syncID = int(v)
            case (3, .varint(let v)): legacyID = Int64(bitPattern: v)
            case (5, .bytes(let b)): track.title = text(b)
            case (7, .varint(let v)): track.totalChapters = max(0, int(v))
            case (100, .varint(let v)): track.mediaID = Int64(bitPattern: v)
            default: break
            }
        }
        if track.mediaID <= 0 { track.mediaID = legacyID }
        guard track.syncID > 0, track.mediaID > 0 else { return nil }
        return track
    }

    /// Current backups keep history at 104 with fields 1 and 2; older Tachiyomi ones at 102 with fields 0 and 1.
    private static func parseHistory(_ data: Data, url urlField: Int, lastRead readField: Int) throws -> History? {
        var url = "", lastRead: Date?
        for (field, value) in try Protobuf.fields(data) {
            switch value {
            case .bytes(let b) where field == urlField: url = Protobuf.string(b)
            case .varint(let v) where field == readField: lastRead = date(v)
            default: break
            }
        }
        guard !url.isEmpty, url.count <= maxTextLength, let lastRead else { return nil }
        return History(url: url, lastRead: lastRead)
    }

    private static func parseCategory(_ data: Data) throws -> Category {
        var category = Category(name: "", order: 0)
        for (field, value) in try Protobuf.fields(data) {
            switch (field, value) {
            case (1, .bytes(let b)): category.name = text(b)
            case (2, .varint(let v)): category.order = Int64(bitPattern: v)
            default: break
            }
        }
        return category
    }

    private static func parseSource(_ data: Data) throws -> Source {
        var source = Source(id: 0, name: "")
        for (field, value) in try Protobuf.fields(data) {
            switch (field, value) {
            case (1, .bytes(let b)): source.name = text(b)
            case (2, .varint(let v)): source.id = Int64(bitPattern: v)
            default: break
            }
        }
        return source
    }

    private static func parseRepo(_ data: Data) throws -> Repo {
        var repo = Repo(baseURL: "", name: "", website: "", fingerprint: "")
        for (field, value) in try Protobuf.fields(data) {
            switch (field, value) {
            case (1, .bytes(let b)): repo.baseURL = text(b)
            case (2, .bytes(let b)): repo.name = text(b)
            case (4, .bytes(let b)): repo.website = text(b)
            case (5, .bytes(let b)): repo.fingerprint = text(b)
            default: break
            }
        }
        return repo
    }

    private static func packed(_ data: Data) throws -> [Int64] {
        var out: [Int64] = []
        var shift: UInt64 = 0, current: UInt64 = 0
        for byte in data {
            if shift < 64 { current |= UInt64(byte & 0x7f) << shift }
            shift += 7
            if byte & 0x80 == 0 {
                out.append(Int64(bitPattern: current))
                current = 0
                shift = 0
            } else if shift >= 70 {
                throw MihonBackupError.invalid
            }
        }
        guard shift == 0 else { throw MihonBackupError.invalid }
        return out
    }

    private static func text(_ data: Data, limit: Int = MihonBackup.maxTextLength) -> String {
        let string = Protobuf.string(data)
        return string.count > limit ? String(string.prefix(limit)) : string
    }

    /// An int32 field: negative values arrive sign-extended to 64 bits.
    private static func int(_ value: UInt64) -> Int { Int(clamping: Int64(bitPattern: value)) }

    /// Milliseconds since 1970; nil for 0, a negative value or one past the year 9999.
    private static func date(_ value: UInt64) -> Date? {
        let ms = Int64(bitPattern: value)
        guard ms > 0, ms < 253_402_300_800_000 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
    }
}

public enum MihonBackupError: Error, Equatable, Sendable {
    case invalid
    case tooLarge
}

extension MihonBackupError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalid: "This isn’t a Mihon or Tachiyomi backup."
        case .tooLarge: "This backup is too large to import."
        }
    }
}

// MARK: - Source ids

/// Mihon names a source by a number made from its name, language and version (`HttpSource.generateId`). Reader numbers
/// sources by their place in the package instead, so a backup's ids are worked out again for each installed source.
public enum MihonSourceID {
    /// The first eight bytes of MD5("name in lower case/lang/version"), read big-endian, with the sign bit cleared.
    public static func make(name: String, lang: String, versionID: Int = 1) -> Int64 {
        let digest = MD5.digest(Array("\(name.lowercased())/\(lang)/\(versionID)".utf8))
        let value = digest.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return Int64(bitPattern: value & 0x7fff_ffff_ffff_ffff)
    }

    /// Sources that changed their scheme bump `versionId`; few have gone past a handful.
    public static let versionIDs = 1...9
}

/// One source inside an installed package, as the engine lists it.
public struct MihonInstalledSource: Hashable, Sendable {
    public var pkg: String
    /// The source's place in its package, as Reader stores it (`SavedSeries.externalSource`).
    public var index: Int
    public var name: String
    public var lang: String

    public init(pkg: String, index: Int, name: String, lang: String) {
        self.pkg = pkg
        self.index = index
        self.name = name
        self.lang = lang
    }
}

public enum MihonSourceMatch {
    /// The installed source for each of `ids`. The id worked out from an installed source's name and language decides.
    /// A source that sets its own id (often one that was renamed) doesn't give that id back, so a backup source whose
    /// name only one installed source has is taken as that one, unless the id is that name's in another language: the
    /// backup names a source without its language. Ids that match nothing are left out.
    public static func match(
        _ ids: Set<Int64>, names: [Int64: String], installed: [MihonInstalledSource]
    ) -> [Int64: MihonInstalledSource] {
        var byID: [Int64: MihonInstalledSource] = [:]
        for source in installed {
            for version in MihonSourceID.versionIDs {
                let id = MihonSourceID.make(name: source.name, lang: source.lang, versionID: version)
                if byID[id] == nil { byID[id] = source }
            }
        }
        let byName = Dictionary(grouping: installed) { $0.name.lowercased() }
        let languages = knownLanguages.union(installed.map(\.lang))
        var out: [Int64: MihonInstalledSource] = [:]
        for id in ids {
            if let source = byID[id] {
                out[id] = source
            } else if let name = names[id]?.lowercased(), !name.isEmpty, let same = byName[name], same.count == 1,
                      !isOtherLanguage(id, name: same[0].name, languages: languages) {
                out[id] = same[0]
            }
        }
        return out
    }

    /// The id is the one `name` would have in a language other than the installed source's.
    static func isOtherLanguage(_ id: Int64, name: String, languages: Set<String>) -> Bool {
        languages.contains { lang in
            MihonSourceID.versionIDs.contains { MihonSourceID.make(name: name, lang: lang, versionID: $0) == id }
        }
    }

    /// Language codes extension sources use, so a same-named source in a language not installed here is recognised.
    static let knownLanguages: Set<String> = [
        "all", "other", "af", "ar", "az", "be", "bg", "bn", "ca", "cs", "cy", "da", "de", "el", "en", "eo", "es", "es-419",
        "et", "eu", "fa", "fi", "fil", "fr", "ga", "gl", "he", "hi", "hr", "hu", "hy", "id", "is", "it", "ja", "jv", "ka",
        "kk", "km", "ko", "la", "lo", "lt", "lv", "mk", "mn", "ms", "my", "ne", "nl", "no", "pl", "pt", "pt-BR", "pt-PT",
        "ro", "ru", "si", "sk", "sl", "sq", "sr", "sv", "sw", "ta", "th", "tl", "tr", "uk", "ur", "uz", "vi", "zh",
        "zh-Hans", "zh-Hant", "zh-TW",
    ]
}

/// A package a repository lists that provides a backup's source: what an import installs when that source isn't here.
public struct MihonRepoPackage: Equatable, Sendable {
    /// Where the repository is in the list `MihonRepoMatch.packages` was given.
    public var repo: Int
    public var source: ExternalSource

    public init(repo: Int, source: ExternalSource) {
        self.repo = repo
        self.source = source
    }
}

public enum MihonRepoMatch {
    /// The package that provides each of `ids`, from the repositories' listings. An id the index gives decides first;
    /// then the id worked out from a listed source's name and language, and a name only one listed source has, as for
    /// installed sources (`MihonSourceMatch`). A package listing no sources stands for one source named after it, in each
    /// of its languages. The first repository wins when two list the same source. Ids no package provides are left out.
    public static func packages(
        for ids: Set<Int64>, names: [Int64: String], repos: [[ExternalSource]]
    ) -> [Int64: MihonRepoPackage] {
        guard !ids.isEmpty else { return [:] }
        var packages: [MihonRepoPackage] = []
        var byGivenID: [Int64: Int] = [:]
        var listed: [MihonInstalledSource] = []
        for (repo, sources) in repos.enumerated() {
            for source in sources {
                let at = packages.count
                packages.append(MihonRepoPackage(repo: repo, source: source))
                for entry in entries(of: source) {
                    if let id = entry.id, byGivenID[id] == nil { byGivenID[id] = at }
                    // The package's place stands in for its name, so a match leads back to it.
                    listed.append(MihonInstalledSource(pkg: String(at), index: 0, name: entry.name, lang: entry.lang))
                }
            }
        }
        var out: [Int64: MihonRepoPackage] = [:]
        var rest = Set<Int64>()
        for id in ids {
            if let at = byGivenID[id] { out[id] = packages[at] } else { rest.insert(id) }
        }
        for (id, match) in MihonSourceMatch.match(rest, names: names, installed: listed) {
            if let at = Int(match.pkg) { out[id] = packages[at] }
        }
        return out
    }

    /// The sources a package lists, or one named after the package ("Tachiyomi: " dropped) in each of its languages.
    static func entries(of source: ExternalSource) -> [ExternalSourceEntry] {
        guard source.entries.isEmpty else { return source.entries }
        var name = source.name
        if name.hasPrefix("Tachiyomi: ") { name.removeFirst("Tachiyomi: ".count) }
        return (source.languages.isEmpty ? [""] : source.languages).map { ExternalSourceEntry(name: name, lang: $0) }
    }
}

// MARK: - What an import adds

/// A series from the backup, reduced to what Reader keeps for a series from an extension.
public struct MihonImportItem: Equatable, Sendable {
    public struct LastRead: Equatable, Sendable {
        public var chapterTitle: String
        /// 1-based place in reading order (oldest first); 0 when unknown.
        public var position: Int
        /// 0-based page the reader was on.
        public var page: Int
        public var finished: Bool
        public var at: Date
    }

    public var sourceID: Int64
    public var url: String
    public var title: String
    public var author: String
    public var artist: String
    public var description: String
    /// Comma separated, as extensions give it.
    public var genre: String
    public var status: Int
    public var thumbnailURL: String
    public var inLibrary: Bool
    public var addedAt: Date?
    /// The first of the series' categories in the backup's order: Reader files a series under one.
    public var categoryName: String?
    /// The series is in more categories than that one.
    public var hasMoreCategories: Bool
    public var readChapterURLs: [String]
    public var chapterCount: Int
    public var lastRead: LastRead?
    /// The series' MyAnimeList and AniList entries, one per service at most.
    public var tracking: [MihonTrackerLink] = []
}

/// A series' entry on a tracking service Reader syncs to, from a backup.
public struct MihonTrackerLink: Equatable, Sendable {
    public enum Service: Hashable, Sendable {
        case myAnimeList, aniList

        /// Mihon's tracker ids (`TrackerManager`): 1 MyAnimeList, 2 AniList. Kitsu, MangaUpdates and the rest are nil.
        public init?(mihonSyncID: Int) {
            switch mihonSyncID {
            case 1: self = .myAnimeList
            case 2: self = .aniList
            default: return nil
            }
        }
    }

    public var service: Service
    public var id: Int
    public var title: String
    public var totalChapters: Int?

    public init(service: Service, id: Int, title: String, totalChapters: Int? = nil) {
        self.service = service
        self.id = id
        self.title = title
        self.totalChapters = totalChapters
    }

    /// The entries of services Reader syncs to, the first for each service. An id too big for one is dropped.
    static func links(_ tracking: [MihonBackup.Track], seriesTitle: String) -> [MihonTrackerLink] {
        var out: [MihonTrackerLink] = []
        for track in tracking {
            guard let service = Service(mihonSyncID: track.syncID), !out.contains(where: { $0.service == service }),
                  let id = Int(exactly: track.mediaID), id <= Int(Int32.max) else { continue }
            out.append(MihonTrackerLink(
                service: service, id: id, title: track.title.isEmpty ? seriesTitle : track.title,
                totalChapters: track.totalChapters > 0 ? track.totalChapters : nil
            ))
        }
        return out
    }
}

extension MihonBackup {
    /// The source name for each id the backup lists.
    public var sourceNames: [Int64: String] {
        Dictionary(sources.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// Library series, plus series outside the library that were read: History lists those with history, and read
    /// marks alone still reach a series already here. Each series once.
    public func importItems() -> [MihonImportItem] {
        let categoryNames = Dictionary(categories.map { ($0.order, $0.name) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var items: [MihonImportItem] = []
        for manga in self.manga {
            let read = manga.chapters.filter(\.read).map(\.url)
            let last = lastRead(manga)
            guard manga.favorite || last != nil || !read.isEmpty else { continue }
            guard seen.insert("\(manga.source)|\(manga.url)").inserted else { continue }
            let filed = manga.categories.filter { categoryNames[$0]?.isEmpty == false }.sorted()
            items.append(MihonImportItem(
                sourceID: manga.source, url: manga.url, title: manga.title, author: manga.author, artist: manga.artist,
                description: manga.description, genre: manga.genres.joined(separator: ", "), status: manga.status,
                thumbnailURL: manga.thumbnailURL, inLibrary: manga.favorite, addedAt: manga.dateAdded,
                categoryName: filed.first.flatMap { categoryNames[$0] }, hasMoreCategories: Set(filed).count > 1,
                readChapterURLs: Array(Set(read)).sorted(), chapterCount: manga.chapters.count, lastRead: last,
                tracking: MihonTrackerLink.links(manga.tracking, seriesTitle: manga.title)
            ))
        }
        return items
    }

    /// The chapter the history says was opened last, with where the reader got to in it.
    private func lastRead(_ manga: Manga) -> MihonImportItem.LastRead? {
        let chapters = Dictionary(manga.chapters.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        guard let latest = manga.history.filter({ chapters[$0.url] != nil }).max(by: { $0.lastRead < $1.lastRead }),
              let chapter = chapters[latest.url] else { return nil }
        // The source lists chapters newest first, and Reader counts them oldest first.
        let count = manga.chapters.count
        let position = chapter.sourceOrder < count ? count - chapter.sourceOrder : 0
        return MihonImportItem.LastRead(
            chapterTitle: chapter.name.isEmpty ? chapter.url : chapter.name, position: position,
            page: chapter.read ? 0 : chapter.lastPageRead, finished: chapter.read, at: latest.lastRead
        )
    }
}

// MARK: - MD5

/// MD5 for source ids only (RFC 1321). Not for anything that needs to be secure.
enum MD5 {
    private static let shifts: [UInt32] = [
        7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
        5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
        4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
        6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
    ]

    private static let table: [UInt32] = [
        0xd76a_a478, 0xe8c7_b756, 0x2420_70db, 0xc1bd_ceee, 0xf57c_0faf, 0x4787_c62a, 0xa830_4613, 0xfd46_9501,
        0x6980_98d8, 0x8b44_f7af, 0xffff_5bb1, 0x895c_d7be, 0x6b90_1122, 0xfd98_7193, 0xa679_438e, 0x49b4_0821,
        0xf61e_2562, 0xc040_b340, 0x265e_5a51, 0xe9b6_c7aa, 0xd62f_105d, 0x0244_1453, 0xd8a1_e681, 0xe7d3_fbc8,
        0x21e1_cde6, 0xc337_07d6, 0xf4d5_0d87, 0x455a_14ed, 0xa9e3_e905, 0xfcef_a3f8, 0x676f_02d9, 0x8d2a_4c8a,
        0xfffa_3942, 0x8771_f681, 0x6d9d_6122, 0xfde5_380c, 0xa4be_ea44, 0x4bde_cfa9, 0xf6bb_4b60, 0xbebf_bc70,
        0x289b_7ec6, 0xeaa1_27fa, 0xd4ef_3085, 0x0488_1d05, 0xd9d4_d039, 0xe6db_99e5, 0x1fa2_7cf8, 0xc4ac_5665,
        0xf429_2244, 0x432a_ff97, 0xab94_23a7, 0xfc93_a039, 0x655b_59c3, 0x8f0c_cc92, 0xffef_f47d, 0x8584_5dd1,
        0x6fa8_7e4f, 0xfe2c_e6e0, 0xa301_4314, 0x4e08_11a1, 0xf753_7e82, 0xbd3a_f235, 0x2ad7_d2bb, 0xeb86_d391,
    ]

    static func digest(_ message: [UInt8]) -> [UInt8] {
        var bytes = message
        let bits = UInt64(message.count) &* 8
        bytes.append(0x80)
        while bytes.count % 64 != 56 { bytes.append(0) }
        for i in 0..<8 { bytes.append(UInt8(truncatingIfNeeded: bits >> (8 * UInt64(i)))) }

        var h: (UInt32, UInt32, UInt32, UInt32) = (0x6745_2301, 0xefcd_ab89, 0x98ba_dcfe, 0x1032_5476)
        var words = [UInt32](repeating: 0, count: 16)
        for chunk in stride(from: 0, to: bytes.count, by: 64) {
            for j in 0..<16 {
                let at = chunk + 4 * j
                words[j] = UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
            }
            var (a, b, c, d) = h
            for i in 0..<64 {
                var f: UInt32
                let g: Int
                switch i {
                case 0..<16: f = (b & c) | (~b & d); g = i
                case 16..<32: f = (d & b) | (~d & c); g = (5 * i + 1) % 16
                case 32..<48: f = b ^ c ^ d; g = (3 * i + 5) % 16
                default: f = c ^ (b | ~d); g = (7 * i) % 16
                }
                f = f &+ a &+ table[i] &+ words[g]
                a = d
                d = c
                c = b
                b = b &+ (f << shifts[i] | f >> (32 - shifts[i]))
            }
            h = (h.0 &+ a, h.1 &+ b, h.2 &+ c, h.3 &+ d)
        }
        return [h.0, h.1, h.2, h.3].flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * UInt32($0))) } }
    }
}

// MARK: - Repositories and the summary

extension MihonBackup {
    /// A backup file bigger than this isn't read. Large libraries come to a few megabytes.
    public static let maxFileBytes = 64 << 20

    /// The repositories to offer after an import: those not added yet, each once. A repository added under its
    /// index.min.json link is the same one as its repo.json link, so neither spelling is offered again.
    public func offeredRepos(known: Set<String>) -> [BackupExternalRepo] {
        let knownBases = Set(known.map(Self.repoBase))
        let fresh = repos.map(\.external).filter { !knownBases.contains(Self.repoBase($0.url)) }
        return BackupExternalRepo.offered(fresh, known: known)
    }

    /// A repository link without its file name or trailing slash, in lower case.
    static func repoBase(_ url: String) -> String { strippedRepoBase(url).lowercased() }

    /// A repository link without its file name or trailing slash, case kept.
    static func strippedRepoBase(_ url: String) -> String {
        var base = url
        while base.hasSuffix("/") { base.removeLast() }
        for suffix in ["/index.min.json", "/repo.json"] where base.lowercased().hasSuffix(suffix) { base.removeLast(suffix.count) }
        return base
    }
}

/// What an import did, as the alert words it.
public struct MihonImportSummary: Equatable, Sendable {
    /// Put in the Library.
    public var added = 0
    /// Already here, and the backup had newer progress or more chapters read.
    public var updated = 0
    /// Not in the backup's library but read, so kept for History.
    public var history = 0
    /// Already here with nothing newer in the backup.
    public var unchanged = 0
    /// Added series that were in more than one category; Reader keeps one.
    public var moreCategories = 0
    /// Series linked to MyAnimeList or AniList as the backup had them. A series linked here already keeps its link.
    public var tracked = 0
    /// Library series whose source isn't installed, by source name.
    public var missing: [String: Int] = [:]
    /// Extensions the import installed for its series, by name.
    public var installed: [String] = []
    /// Extensions a repository lists for the series that couldn't be installed, by name.
    public var notInstalled: [String] = []
    /// Extension repositories that couldn't be read while looking for the series' extensions.
    public var unreachableRepos = 0

    public init() {}

    public static let unknownSource = "a source the backup doesn’t name"

    public var text: String {
        var lines: [String] = []
        if !installed.isEmpty {
            let count = installed.count == 1 ? "1 extension" : "\(installed.count) extensions"
            lines.append("Installed \(count) for this backup: \(Self.list(installed)).")
        }
        lines.append(added > 0 ? "Added \(Self.series(added)) to the Library." : "No series were added to the Library.")
        if updated > 0 { lines.append("Brought reading progress forward on \(Self.series(updated)).") }
        if unchanged > 0 { lines.append("\(Self.series(unchanged).capitalizedFirst) already here had nothing newer.") }
        if history > 0 { lines.append("Kept reading history for \(Self.series(history)) outside the Library.") }
        if tracked > 0 { lines.append("Linked \(Self.series(tracked)) to MyAnimeList or AniList, as in the backup.") }
        if moreCategories > 0 {
            lines.append("Reader keeps one category per series, so \(Self.series(moreCategories)) went into the first of theirs.")
        }
        let missingCount = missing.values.reduce(0, +)
        if missingCount > 0 {
            let sorted = missing.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            var names = sorted.prefix(6).map { "\($0.key) (\($0.value))" }
            if sorted.count > 6 { names.append("\(sorted.count - 6) more") }
            lines.append(
                "\(Self.series(missingCount).capitalizedFirst) \(missingCount == 1 ? "needs" : "need") a source that isn’t installed: \(names.joined(separator: ", ")). "
                    + advice
            )
        }
        return lines.joined(separator: " ")
    }

    /// What to do about the series still missing a source: why their extensions weren't installed comes first.
    private var advice: String {
        let again = "then import the backup again to add them."
        if !notInstalled.isEmpty {
            return "Couldn’t install \(Self.list(notInstalled)). Check your connection and repositories under Browse, \(again)"
        }
        if unreachableRepos > 0 {
            let repos = unreachableRepos == 1 ? "1 repository" : "\(unreachableRepos) repositories"
            return "Couldn’t reach \(repos) to look for those extensions. Check your connection, \(again)"
        }
        return "No repository added here lists those extensions. Add one that does under Browse, \(again)"
    }

    /// Up to six names, then how many more.
    private static func list(_ names: [String]) -> String {
        var shown = Array(names.prefix(6))
        if names.count > 6 { shown.append("\(names.count - 6) more") }
        return shown.joined(separator: ", ")
    }

    private static func series(_ count: Int) -> String { "\(count) series" }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
