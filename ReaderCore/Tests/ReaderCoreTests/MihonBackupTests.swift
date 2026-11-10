import Foundation
import Testing
@testable import ReaderCore

@Suite struct MihonBackupTests {
    // MARK: fixtures, built with the protobuf encoder from ExternalRepoTests

    private typealias PB = ExternalRepoTests

    private static func long(_ field: Int, _ value: Int64) -> [UInt8] { PB.num(field, UInt64(bitPattern: value)) }

    private static func chapter(
        _ url: String, _ name: String, read: Bool = false, page: Int64 = 0, order: Int64 = 0
    ) -> [UInt8] {
        PB.msg(16, PB.str(1, url) + PB.str(2, name) + (read ? PB.num(4, 1) : []) + long(6, page)
            + PB.num(8, 1_600_000_000_000) + [0x4d, 0, 0, 0x80, 0x3f] + long(10, order))  // field 9 is a fixed32 float
    }

    private static func history(_ url: String, at ms: Int64) -> [UInt8] {
        PB.msg(104, PB.str(1, url) + long(2, ms) + long(3, 60_000))
    }

    private static let sourceID: Int64 = 2_499_283_573_021_220_255  // MangaDex (en)

    private static func manga(_ url: String, title: String, extra: [UInt8] = []) -> [UInt8] {
        PB.msg(1, long(1, sourceID) + PB.str(2, url) + PB.str(3, title) + extra)
    }

    // Split up so the type checker doesn't have to take one long chain of `+` at once.
    private static let details: [UInt8] = PB.str(4, "Artist") + PB.str(5, "Author") + PB.str(6, "About it")
    private static let genres: [UInt8] = PB.str(7, "Action") + PB.str(7, "Comedy") + PB.num(8, 1)
    private static let cover: [UInt8] = PB.str(9, "https://x.test/1.jpg") + long(13, 1_700_000_000_000)
    private static let chapters: [UInt8] = chapter("/c/3", "Chapter 3", order: 0) + chapter("/c/2", "Chapter 2", page: 7, order: 1)
        + chapter("/c/1", "Chapter 1", read: true, order: 2)
    private static let filed: [UInt8] = long(17, 5) + long(17, 2)
    private static let read: [UInt8] = history("/c/1", at: 1_700_000_100_000) + history("/c/2", at: 1_700_000_200_000)
    // AniList (2) and MyAnimeList (1), a second AniList entry, Kitsu (3), and one naming no series.
    private static let aniListBody: [UInt8] = PB.num(1, 2) + long(2, 900) + PB.str(5, "One (AniList)")
    private static let aniListRest: [UInt8] = PB.num(7, 120) + [0x35, 0, 0, 0x20, 0x41] + long(100, 30_002)  // field 6 is a fixed32 float
    private static let aniListTrack: [UInt8] = PB.msg(18, aniListBody + aniListRest)
    private static let malTrack: [UInt8] = PB.msg(18, PB.num(1, 1) + long(2, 0) + PB.num(3, 2) + PB.str(5, ""))  // id in old field 3
    private static let otherTracks: [UInt8] = PB.msg(18, PB.num(1, 2) + long(100, 99)) + PB.msg(18, PB.num(1, 3) + long(100, 5))
        + PB.msg(18, PB.num(1, 1) + PB.str(5, "No id"))
    private static let tracking: [UInt8] = aniListTrack + malTrack + otherTracks
    private static let first: [UInt8] = manga("/title/1", title: "One", extra: details + genres + cover + chapters + filed + read + tracking)
    private static let readOnce: [UInt8] = PB.num(100, 0) + chapter("/c/x", "X", read: true) + history("/c/x", at: 1_700_000_300_000)
    private static let others: [UInt8] = manga("/title/2", title: "Read once", extra: readOnce)
        + manga("/title/3", title: "Browsed", extra: PB.num(100, 0))
        + manga("/title/4", title: "Marked read", extra: PB.num(100, 0) + chapter("/c/y", "Y", read: true))
        + manga("", title: "No url")
    private static let categories: [UInt8] = PB.msg(2, PB.str(1, "Later") + long(2, 5)) + PB.msg(2, PB.str(1, "Reading") + long(2, 2))
    private static let sources: [UInt8] = PB.msg(101, PB.str(1, "MangaDex") + long(2, sourceID))
        + PB.msg(104, PB.str(1, "preference"))  // preferences are skipped
    private static let repoBody: [UInt8] = PB.str(1, "https://repo.test/extensions/repo") + PB.str(2, "Repo") + PB.str(3, "r")
        + PB.str(4, "https://repo.test") + PB.str(5, "ab12")
    private static let full: [UInt8] = first + others + categories + sources + PB.msg(106, repoBody)

    // MARK: source ids

    @Test func md5MatchesKnownDigests() {
        let hex = { (text: String) in MD5.digest(Array(text.utf8)).map { String(format: "%02x", $0) }.joined() }
        #expect(hex("") == "d41d8cd98f00b204e9800998ecf8427e")
        #expect(hex("abc") == "900150983cd24fb0d6963f7d28e17f72")
        #expect(hex(String(repeating: "x", count: 100)) == "aed563ecafb4bcc5654c597a421547b2")  // two blocks
    }

    @Test func sourceIDsAreMihons() {
        #expect(MihonSourceID.make(name: "MangaDex", lang: "en") == 2_499_283_573_021_220_255)
        #expect(MihonSourceID.make(name: "Asura Scans", lang: "en") == 6_247_824_327_199_706_550)
        #expect(MihonSourceID.make(name: "Sample Source", lang: "en", versionID: 2) == 2_680_077_502_494_881_702)
        #expect(MihonSourceID.make(name: "Sample Source", lang: "fr") == 3_313_851_549_851_289_808)
    }

    @Test func matchesByIDThenByAUniqueName() {
        let mangadexEN = MihonInstalledSource(pkg: "ext.mangadex", index: 0, name: "MangaDex", lang: "en")
        let mangadexFR = MihonInstalledSource(pkg: "ext.mangadex", index: 1, name: "MangaDex", lang: "fr")
        let sample = MihonInstalledSource(pkg: "ext.sample", index: 0, name: "Sample Source", lang: "en")
        let renamed = MihonInstalledSource(pkg: "ext.renamed", index: 0, name: "New Name", lang: "en")
        let installed = [mangadexEN, mangadexFR, sample, renamed]
        let frID = MihonSourceID.make(name: "MangaDex", lang: "fr")
        let bumped = MihonSourceID.make(name: "Sample Source", lang: "en", versionID: 2)
        let names: [Int64: String] = [111: "New Name", 222: "MangaDex", 333: "Gone"]

        let matched = MihonSourceMatch.match([Self.sourceID, frID, bumped, 111, 222, 333], names: names, installed: installed)
        #expect(matched[Self.sourceID] == mangadexEN)
        #expect(matched[frID] == mangadexFR)
        #expect(matched[bumped] == sample, "a source that bumped versionId still matches")
        #expect(matched[111] == renamed, "a source with its own id matches by its unique name")
        #expect(matched[222] == nil, "two installed sources share that name, so neither is guessed")
        #expect(matched[333] == nil)
    }

    @Test func aSameNamedSourceInAnotherLanguageIsNotTaken() {
        let english = MihonInstalledSource(pkg: "ext.en.foo", index: 0, name: "Foo", lang: "en")
        let french = MihonSourceID.make(name: "Foo", lang: "fr")
        let ownID: Int64 = 777  // set by the source itself, so it is no language's
        let matched = MihonSourceMatch.match([french, ownID], names: [french: "Foo", ownID: "Foo"], installed: [english])
        #expect(matched[french] == nil, "the backup's Foo is the French one")
        #expect(matched[ownID] == english)
    }

    // MARK: packages in repositories

    private static func package(_ name: String, _ pkg: String, langs: [String] = ["en"], entries: [ExternalSourceEntry] = []) -> ExternalSource {
        ExternalSource(name: name, packageName: pkg, languages: langs, versionCode: 1, versionName: "1", nsfw: false, sourceCount: 1, entries: entries)
    }

    @Test func repoPackagesMatchByGivenIDThenWorkedOutIDThenUniqueName() {
        let own: Int64 = 4_242
        let mangadex = Self.package("Tachiyomi: MangaDex", "ext.mangadex", langs: ["en", "fr"], entries: [
            ExternalSourceEntry(name: "MangaDex", lang: "en"), ExternalSourceEntry(name: "MangaDex", lang: "fr"),
        ])
        let custom = Self.package("Tachiyomi: Custom", "ext.custom", entries: [ExternalSourceEntry(id: own, name: "Custom", lang: "en")])
        let renamed = Self.package("Tachiyomi: New Name", "ext.renamed", entries: [ExternalSourceEntry(name: "New Name", lang: "en")])
        let bare = Self.package("Tachiyomi: Asura Scans", "ext.asura")  // lists no sources
        let frID = MihonSourceID.make(name: "MangaDex", lang: "fr")
        let asuraID = MihonSourceID.make(name: "Asura Scans", lang: "en")
        let names: [Int64: String] = [111: "New Name", 333: "Gone"]

        let found = MihonRepoMatch.packages(
            for: [Self.sourceID, frID, own, asuraID, 111, 333], names: names, repos: [[mangadex, custom], [renamed, bare]]
        )
        #expect(found[Self.sourceID] == MihonRepoPackage(repo: 0, source: mangadex))
        #expect(found[frID]?.source.packageName == "ext.mangadex")
        #expect(found[own] == MihonRepoPackage(repo: 0, source: custom), "an id the index gives is found though no name makes it")
        #expect(found[asuraID] == MihonRepoPackage(repo: 1, source: bare), "a package listing no sources is named after itself")
        #expect(found[111]?.source.packageName == "ext.renamed", "a unique name matches as for installed sources")
        #expect(found[333] == nil)
    }

    @Test func theFirstRepositoryListingASourceWins() {
        let first = Self.package("A", "ext.a.one", entries: [ExternalSourceEntry(name: "A", lang: "en")])
        let second = Self.package("A", "ext.a.two", entries: [ExternalSourceEntry(name: "A", lang: "en")])
        let id = MihonSourceID.make(name: "A", lang: "en")
        #expect(MihonRepoMatch.packages(for: [id], names: [:], repos: [[first], [second]])[id]?.repo == 0)
        #expect(MihonRepoMatch.packages(for: [], names: [:], repos: [[first]]).isEmpty)
    }

    // MARK: decoding

    @Test func decodesTheLibrary() throws {
        let backup = try MihonBackup.decode(PB.gzip(Self.full))
        #expect(backup.manga.count == 4, "the series with no url is dropped")
        let one = backup.manga[0]
        #expect(one.source == Self.sourceID)
        #expect(one.url == "/title/1")
        #expect(one.title == "One")
        #expect(one.artist == "Artist")
        #expect(one.author == "Author")
        #expect(one.description == "About it")
        #expect(one.genres == ["Action", "Comedy"])
        #expect(one.status == 1)
        #expect(one.thumbnailURL == "https://x.test/1.jpg")
        #expect(one.dateAdded == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(one.favorite, "favorite is left out when true, its default")
        #expect(one.categories == [5, 2])
        #expect(one.chapters.map(\.url) == ["/c/3", "/c/2", "/c/1"])
        #expect(one.chapters[1].lastPageRead == 7)
        #expect(one.chapters[1].sourceOrder == 1)
        #expect(one.chapters[2].read)
        #expect(one.chapters[0].dateUpload == 1_600_000_000_000)
        #expect(one.history == [
            MihonBackup.History(url: "/c/1", lastRead: Date(timeIntervalSince1970: 1_700_000_100)),
            MihonBackup.History(url: "/c/2", lastRead: Date(timeIntervalSince1970: 1_700_000_200)),
        ])
        #expect(one.tracking == [
            MihonBackup.Track(syncID: 2, mediaID: 30_002, title: "One (AniList)", totalChapters: 120),
            MihonBackup.Track(syncID: 1, mediaID: 2),
            MihonBackup.Track(syncID: 2, mediaID: 99),
            MihonBackup.Track(syncID: 3, mediaID: 5),
        ], "an entry naming no series is dropped")
        #expect(backup.manga[1].tracking.isEmpty)
        #expect(!backup.manga[1].favorite)
        #expect(backup.categories == [.init(name: "Later", order: 5), .init(name: "Reading", order: 2)])
        #expect(backup.sources == [.init(id: Self.sourceID, name: "MangaDex")])
        #expect(backup.repos == [.init(baseURL: "https://repo.test/extensions/repo", name: "Repo", website: "https://repo.test", fingerprint: "ab12")])
    }

    @Test func readsAnInflatedBackupToo() throws {
        let backup = try MihonBackup.decode(Data(Self.full))
        #expect(backup.manga.count == 4)
    }

    @Test func readsOlderHistoryAndPackedCategories() throws {
        let packed: [UInt8] = PB.msg(17, PB.varint(3) + PB.varint(300))
        let old = PB.msg(102, PB.str(0, "/c/1") + Self.long(1, 1_500_000_000_000))
        let data = Self.manga("/t", title: "Old", extra: Self.chapter("/c/1", "One") + packed + old)
        let manga = try MihonBackup.decode(PB.gzip(data)).manga[0]
        #expect(manga.categories == [3, 300])
        #expect(manga.history == [MihonBackup.History(url: "/c/1", lastRead: Date(timeIntervalSince1970: 1_500_000_000))])
    }

    @Test func rejectsWhatIsNotABackup() {
        #expect(throws: MihonBackupError.invalid) { try MihonBackup.decode(Data("not a backup".utf8)) }
        #expect(throws: MihonBackupError.invalid) { try MihonBackup.decode(Data()) }
        #expect(throws: MihonBackupError.invalid) { try MihonBackup.decode(Data([0x1f, 0x8b, 8, 0, 1, 2, 3])) }
        // A length running past the end of the data.
        #expect(throws: MihonBackupError.invalid) { try MihonBackup.decode(PB.gzip([0x0a, 0x7f, 1, 2])) }
        // Well-formed protobuf with none of the fields a backup has.
        #expect(throws: MihonBackupError.invalid) { try MihonBackup.decode(PB.gzip(PB.str(7, "something else"))) }
    }

    @Test func cutsLongTextAndDropsLongURLs() throws {
        let long = String(repeating: "a", count: MihonBackup.maxTextLength + 10)
        let data = Self.manga("/t", title: long, extra: Self.chapter("/" + long, "Too long") + Self.chapter("/ok", "Fine"))
            + Self.manga("/" + long, title: "Dropped")
        let backup = try MihonBackup.decode(PB.gzip(data))
        #expect(backup.manga.count == 1)
        #expect(backup.manga[0].title.count == MihonBackup.maxTextLength)
        #expect(backup.manga[0].chapters.map(\.url) == ["/ok"])
    }

    // MARK: what an import adds

    @Test func importItemsKeepLibraryAndReadSeries() throws {
        let items = try MihonBackup.decode(PB.gzip(Self.full)).importItems()
        #expect(items.map(\.url) == ["/title/1", "/title/2", "/title/4"], "a series that was only browsed is left out")

        let one = items[0]
        #expect(one.inLibrary)
        #expect(one.genre == "Action, Comedy")
        #expect(one.categoryName == "Reading", "the first category in the backup's order")
        #expect(one.hasMoreCategories)
        #expect(one.readChapterURLs == ["/c/1"])
        #expect(one.chapterCount == 3)
        #expect(one.addedAt == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(one.tracking == [
            MihonTrackerLink(service: .aniList, id: 30_002, title: "One (AniList)", totalChapters: 120),
            MihonTrackerLink(service: .myAnimeList, id: 2, title: "One"),
        ], "the first entry for each service Reader syncs to; Kitsu is left out; a missing title is the series'")
        // Chapter 2 was opened last. It is second from the top of the source's list, so second in reading order.
        #expect(one.lastRead == MihonImportItem.LastRead(
            chapterTitle: "Chapter 2", position: 2, page: 7, finished: false, at: Date(timeIntervalSince1970: 1_700_000_200)
        ))

        let two = items[1]
        #expect(!two.inLibrary, "read but not in the library: it goes to History")
        #expect(two.readChapterURLs == ["/c/x"])
        #expect(two.lastRead == MihonImportItem.LastRead(
            chapterTitle: "X", position: 1, page: 0, finished: true, at: Date(timeIntervalSince1970: 1_700_000_300)
        ))
        #expect(two.categoryName == nil)
        #expect(two.tracking.isEmpty)
    }

    @Test func trackerLinksKeepOnlyIDsTheServicesTake() {
        let tracks = [
            MihonBackup.Track(syncID: 1, mediaID: Int64(Int32.max) + 1),
            MihonBackup.Track(syncID: 1, mediaID: 21, totalChapters: 0),
            MihonBackup.Track(syncID: 7, mediaID: 4),  // MangaUpdates
        ]
        #expect(MihonTrackerLink.links(tracks, seriesTitle: "S") == [MihonTrackerLink(service: .myAnimeList, id: 21, title: "S")])
        #expect(MihonTrackerLink.Service(mihonSyncID: 2) == .aniList)
        #expect(MihonTrackerLink.Service(mihonSyncID: 3) == nil)
    }

    @Test func importItemsTakeEachSeriesOnce() throws {
        let data = Self.manga("/t", title: "First") + Self.manga("/t", title: "Again")
        let items = try MihonBackup.decode(PB.gzip(data)).importItems()
        #expect(items.map(\.title) == ["First"])
    }

    @Test func aFinishedLastChapterStartsAtItsFirstPage() throws {
        let data = Self.manga("/t", title: "T", extra:
            Self.chapter("/c/2", "Two", order: 0) + Self.chapter("/c/1", "One", read: true, page: 19, order: 1)
            + Self.history("/c/1", at: 1_700_000_000_000) + Self.history("/gone", at: 1_800_000_000_000))
        let last = try #require(try MihonBackup.decode(PB.gzip(data)).importItems().first?.lastRead)
        #expect(last.chapterTitle == "One", "history for a chapter the backup doesn't list is ignored")
        #expect(last.position == 1)
        #expect(last.finished)
        #expect(last.page == 0)
    }

    // MARK: repositories

    @Test func reposBecomeRepoJSONLinks() {
        let base = MihonBackup.Repo(baseURL: "https://repo.test/ext/repo", name: "R", website: "w", fingerprint: "ab")
        #expect(base.external.url == "https://repo.test/ext/repo/repo.json")
        #expect(base.external.fingerprint == "ab")
        for spelled in ["https://repo.test/ext/repo/", "https://repo.test/ext/repo/index.min.json", "https://repo.test/ext/repo/repo.json"] {
            let repo = MihonBackup.Repo(baseURL: spelled, name: "R", website: "w", fingerprint: "ab")
            #expect(repo.external.url == "https://repo.test/ext/repo/repo.json")
        }
    }

    @Test func offersOnlyReposNotAddedUnderEitherLink() {
        let backup = MihonBackup(manga: [], repos: [
            .init(baseURL: "https://a.test/repo", name: "A", website: "", fingerprint: "aa"),
            .init(baseURL: "https://b.test/repo", name: "B", website: "", fingerprint: "bb"),
            .init(baseURL: "https://b.test/repo/", name: "B again", website: "", fingerprint: "bb"),
            .init(baseURL: "file:///etc", name: "Local", website: "", fingerprint: ""),
        ])
        let offered = backup.offeredRepos(known: ["https://a.test/repo/index.min.json"])
        #expect(offered.map(\.url) == ["https://b.test/repo/repo.json"])
        #expect(offered.map(\.fingerprint) == ["bb"])
    }

    // MARK: summary

    @Test func summaryNamesWhatWasAddedAndWhatIsMissing() {
        var summary = MihonImportSummary()
        summary.added = 3
        summary.updated = 1
        summary.history = 2
        summary.moreCategories = 1
        summary.tracked = 2
        summary.missing = ["MangaDex": 4, "Asura Scans": 1]
        #expect(summary.text == "Added 3 series to the Library. Brought reading progress forward on 1 series. "
            + "Kept reading history for 2 series outside the Library. "
            + "Linked 2 series to MyAnimeList or AniList, as in the backup. "
            + "Reader keeps one category per series, so 1 series went into the first of theirs. "
            + "5 series need a source that isn’t installed: MangaDex (4), Asura Scans (1). "
            + "No repository added here lists those extensions. Add one that does under Browse, then import the backup again to add them.")

        var none = MihonImportSummary()
        none.unchanged = 2
        none.missing = ["X": 1]
        #expect(none.text == "No series were added to the Library. 2 series already here had nothing newer. "
            + "1 series needs a source that isn’t installed: X (1). "
            + "No repository added here lists those extensions. Add one that does under Browse, then import the backup again to add them.")
    }

    @Test func summaryNamesTheExtensionsItInstalledAndTheOnesItCouldNot() {
        var summary = MihonImportSummary()
        summary.installed = ["Manhwa18.cc", "Mangahasu"]
        summary.notInstalled = ["MangaHub"]
        summary.added = 832
        summary.missing = ["MangaHub": 2]
        #expect(summary.text == "Installed 2 extensions for this backup: Manhwa18.cc, Mangahasu. Added 832 series to the Library. "
            + "2 series need a source that isn’t installed: MangaHub (2). "
            + "Couldn’t install MangaHub. Check your connection and repositories under Browse, then import the backup again to add them.")

        var offline = MihonImportSummary()
        offline.unreachableRepos = 2
        offline.missing = ["Manhwa18.cc": 3]
        #expect(offline.text == "No series were added to the Library. 3 series need a source that isn’t installed: Manhwa18.cc (3). "
            + "Couldn’t reach 2 repositories to look for those extensions. Check your connection, then import the backup again to add them.")

        var one = MihonImportSummary()
        one.installed = ["Manhwa18.cc"]
        one.added = 1
        #expect(one.text == "Installed 1 extension for this backup: Manhwa18.cc. Added 1 series to the Library.")
    }

    @Test func summaryListsSixSourcesAtMost() {
        var summary = MihonImportSummary()
        summary.missing = Dictionary(uniqueKeysWithValues: (1...8).map { ("S\($0)", $0) })
        #expect(summary.text.contains("S8 (8), S7 (7), S6 (6), S5 (5), S4 (4), S3 (3), 2 more."))
    }
}
