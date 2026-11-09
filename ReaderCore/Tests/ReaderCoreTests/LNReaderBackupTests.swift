import Foundation
import Testing
import ZIPFoundation
@testable import ReaderCore

@Suite struct LNReaderBackupTests {
    private let utc = TimeZone(identifier: "UTC")!

    private func temp() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A ZIP holding `files` (path to JSON text), as LNReader writes one.
    private func zip(_ files: [(String, String)]) throws -> URL {
        let url = try temp().appendingPathComponent("lnreader_backup.zip")
        let archive = try Archive(url: url, accessMode: .create)
        for (path, text) in files {
            let data = Data(text.utf8)
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return url
    }

    /// LNReader 2.1: booleans as JSON booleans, the manifest with its sections.
    private func modernBackup() throws -> URL {
        let library = """
        {"chapters":[
          {"id":11,"novelId":1,"path":"/c/1","name":"Chapter 1","releaseTime":null,"readTime":"2026-10-01 08:00:00",
           "bookmark":false,"unread":false,"isDownloaded":false,"updatedTime":null,"chapterNumber":1,"page":"1","position":0,"progress":100},
          {"id":12,"novelId":1,"path":"/c/2","name":"Chapter 2","readTime":"2026-10-02 09:30:00","unread":true,"page":"1","position":1,"progress":40},
          {"id":13,"novelId":1,"path":"/c/3","name":"Chapter 3","readTime":null,"unread":true,"page":"1","position":2,"progress":null}
        ],"id":1,"path":"/novel/one","pluginId":"boxnovel","name":"One","cover":"https://example.com/one.jpg","summary":"About",
        "author":"A","artist":null,"status":"Ongoing","genres":"Action, Drama","inLibrary":true,"isLocal":false,"totalPages":0}
        """
        let history = """
        {"chapters":[{"id":21,"novelId":2,"path":"/h/1","name":"Start","readTime":"2026-09-01 10:00:00","unread":true,"page":"1","position":0,"progress":10}],
        "id":2,"path":"/novel/two","pluginId":"novelfull","name":"Two","cover":"file:///storage/emulated/0/Android/data/com.rajarsheechatterjee.LNReader/files/Novels/novelfull/2/cover.png",
        "inLibrary":false,"isLocal":false}
        """
        let browsed = """
        {"chapters":[{"id":31,"novelId":3,"path":"/b/1","name":"Never read","readTime":null,"unread":true}],
        "id":3,"path":"/novel/three","pluginId":"novelfull","name":"Three","inLibrary":false,"isLocal":false}
        """
        let local = """
        {"chapters":[],"id":4,"path":"/local/book.epub","pluginId":"local","name":"My EPUB","inLibrary":true,"isLocal":true}
        """
        let categories = """
        [{"id":1,"name":"Default","sort":1,"novelIds":[4]},{"id":2,"name":"Local","sort":2,"novelIds":[4]},
         {"id":5,"name":"Later","sort":4,"novelIds":[1]},{"id":6,"name":"Reading","sort":3,"novelIds":[1]}]
        """
        return try zip([
            ("Version.json", #"{"appVersion":"2.1.3","formatVersion":2,"sections":{"library":true,"settings":true,"plugins":true,"downloadedFiles":true}}"#),
            ("NovelAndChapters/1.json", library), ("NovelAndChapters/2.json", history), ("NovelAndChapters/3.json", browsed),
            ("NovelAndChapters/4.json", local), ("NovelAndChapters/5.json", "not json"),
            ("Category.json", categories),
            ("Plugins.json", #"[{"id":"boxnovel","name":"BoxNovel","site":"https://boxnovel.com","lang":"English","version":"1.0.0"}]"#),
            ("Setting.json", "{}"), ("novel-files.zip", "skipped"),
        ])
    }

    @Test func readsAModernBackup() throws {
        let backup = try LNReaderBackup.read(from: modernBackup(), timeZone: utc)
        #expect(backup.formatVersion == 2)
        #expect(backup.novels.map(\.id) == [1, 2, 3, 4])
        #expect(backup.pluginName("boxnovel") == "BoxNovel")
        #expect(backup.pluginName("novelfull") == "novelfull")
        #expect(backup.localNovelCount == 1)

        let one = try #require(backup.novels.first)
        #expect(one.pluginID == "boxnovel")
        #expect(one.cover == "https://example.com/one.jpg")
        #expect(one.chapterCount == 3)
        // The chapter read last by time, not the last one marked read.
        #expect(one.lastRead == LNReaderBackup.LastRead(
            chapterTitle: "Chapter 2", position: 2, progression: 0.4, at: Date(timeIntervalSince1970: 1_790_933_400)
        ))
        // A cover LNReader saved on its device can't be loaded here.
        #expect(backup.novels[1].cover == nil)
    }

    @Test func importsTheLibraryAndHistory() throws {
        let items = try LNReaderBackup.read(from: modernBackup(), timeZone: utc).importItems()
        // The novel never read outside the library and the local file are left out.
        #expect(items.map(\.path) == ["/novel/one", "/novel/two"])
        let one = items[0]
        #expect(one.inLibrary)
        // Reader keeps one category: the first by LNReader's order, never Default or Local.
        #expect(one.categoryName == "Reading")
        #expect(one.hasMoreCategories)
        let two = items[1]
        #expect(!two.inLibrary)
        #expect(two.categoryName == nil)
        #expect(two.lastRead?.chapterTitle == "Start")
        #expect(two.lastRead?.progression == 0.1)
    }

    /// LNReader 2.0 wrote rows straight from SQLite: 0 and 1 for booleans, and an older manifest.
    @Test func readsAnOlderBackupInAFolder() throws {
        let novel = """
        {"chapters":[{"id":"7","novelId":9,"path":"/c/a","name":"A","readTime":"2025-01-05T12:00:00Z","unread":0,"page":1,"position":"0","progress":"100"},
                     {"id":8,"novelId":9,"path":"/c/b","name":"B","readTime":null,"unread":1,"page":1,"position":1}],
        "id":9,"path":"/n","pluginId":"wuxiaworld","name":"Old","inLibrary":1,"isLocal":0}
        """
        let url = try zip([
            ("BackupData/Version.json", #"{"version":"2.0.3"}"#),
            ("BackupData/NovelAndChapters/9.json", novel),
            ("BackupData/Category.json", #"[{"id":3,"name":"Mine","sort":"3","novelIds":[9]}]"#),
            ("__MACOSX/BackupData/NovelAndChapters/._9.json", "junk"),
        ])
        let backup = try LNReaderBackup.read(from: url, timeZone: utc)
        #expect(backup.formatVersion == 1)
        let item = try #require(backup.importItems().first)
        #expect(item.inLibrary)
        #expect(item.categoryName == "Mine")
        #expect(item.chapterCount == 2)
        #expect(item.lastRead?.progression == 1)
        #expect(item.lastRead?.position == 1)
        #expect(item.lastRead?.at == Date(timeIntervalSince1970: 1_736_078_400))
    }

    @Test func refusesWhatIsNotAnLNReaderBackup() throws {
        #expect(throws: LNReaderBackupError.invalid) { try LNReaderBackup.read(from: try zip([("backup.json", "{}")])) }
        let notZip = try temp().appendingPathComponent("x.zip")
        try Data("plain text".utf8).write(to: notZip)
        #expect(throws: LNReaderBackupError.invalid) { try LNReaderBackup.read(from: notZip) }
    }

    @Test func stopsAtTheByteLimit() throws {
        let url = try modernBackup()
        #expect(throws: LNReaderBackupError.tooLarge) { try LNReaderBackup.read(from: url, maxTotalBytes: 600) }
    }

    @Test func placesOnlyTheBackupsOwnFiles() {
        #expect(LNReaderBackup.place(of: "Version.json") == .version)
        #expect(LNReaderBackup.place(of: "BackupData/Category.json") == .categories)
        #expect(LNReaderBackup.place(of: "NovelAndChapters/12.json") == .novel)
        #expect(LNReaderBackup.place(of: "BackupData/NovelAndChapters/12.json") == .novel)
        #expect(LNReaderBackup.place(of: "Covers/12") == nil)
        #expect(LNReaderBackup.place(of: "a/b/Category.json") == nil)
        #expect(LNReaderBackup.place(of: "NovelAndChapters/../Version.json") == nil)
        #expect(LNReaderBackup.place(of: "NovelAndChapters/._12.json") == nil)
        #expect(LNReaderBackup.place(of: "/Version.json") == nil)
    }

    @Test func summaryNamesWhatIsMissing() {
        var summary = LNReaderImportSummary()
        summary.added = 2
        summary.local = 1
        summary.missing = ["BoxNovel": 3]
        #expect(summary.text == "Added 2 novels to the Library. "
            + "1 novel imported into LNReader as files was left out: their files aren’t in the backup. "
            + "3 novels need a novel source that isn’t installed: BoxNovel (3). "
            + "No novel repository added here lists those sources. Add one that does under Browse › Extensions, then import the backup again to add them.")
    }

    @Test func summaryNamesThePluginsItInstalledAndWhyOthersAreMissing() {
        var summary = LNReaderImportSummary()
        summary.installed = ["BoxNovel", "NovelBin"]
        summary.notInstalled = ["Wuxia World"]
        summary.added = 40
        summary.missing = ["Wuxia World": 2]
        #expect(summary.text == "Installed 2 novel sources for this backup: BoxNovel, NovelBin. Added 40 novels to the Library. "
            + "2 novels need a novel source that isn’t installed: Wuxia World (2). "
            + "Couldn’t install Wuxia World. Check your connection and repositories under Browse › Extensions, then import the backup again to add them.")

        var mixed = LNReaderImportSummary()
        mixed.notInstalled = ["BoxNovel"]
        mixed.notListed = ["NovelBin"]
        mixed.missing = ["BoxNovel": 2, "NovelBin": 3]
        #expect(mixed.text.hasSuffix("Couldn’t install BoxNovel. No novel repository added here lists NovelBin. "
            + "Check your connection, and add a repository that lists the rest under Browse › Extensions, then import the backup again to add them."))
        mixed.unreachableRepos = 1
        #expect(mixed.text.hasSuffix("Couldn’t install BoxNovel. Couldn’t reach 1 repository to look for NovelBin. "
            + "Check your connection and repositories under Browse › Extensions, then import the backup again to add them."))

        var offline = LNReaderImportSummary()
        offline.unreachableRepos = 1
        offline.missing = ["BoxNovel": 1]
        #expect(offline.text == "No novels were added to the Library. 1 novel needs a novel source that isn’t installed: BoxNovel (1). "
            + "Couldn’t reach 1 repository to look for those sources. Check your connection, then import the backup again to add them.")
    }

    // MARK: Export

    private func exportSample() -> [LNReaderExport.Novel] {
        let chapters = (1...4).map { NovelPluginChapter(name: "Chapter \($0)", path: "/c/\($0)", chapterNumber: Double($0)) }
        return [
            LNReaderExport.Novel(
                pluginID: "boxnovel", path: "/novel/one", name: "One", cover: "https://example.com/one.jpg", status: "Ongoing",
                inLibrary: true, categoryName: "Reading", chapters: chapters, currentChapter: 2, progression: 0.25,
                lastReadAt: Date(timeIntervalSince1970: 1_790_933_400)
            ),
            LNReaderExport.Novel(pluginID: "novelfull", path: "/novel/two", name: "Two", inLibrary: true),
            LNReaderExport.Novel(
                pluginID: "novelfull", path: "/novel/three", name: "Three", inLibrary: false, chapters: chapters,
                currentChapter: 0, progression: 1, lastReadAt: Date(timeIntervalSince1970: 1_791_000_000)
            ),
        ]
    }

    @Test func exportReadsBackAsTheSameNovels() throws {
        let url = try temp().appendingPathComponent("export.zip")
        try LNReaderExport.write(
            exportSample(), categories: ["Reading", "reading", " ", "Empty"], to: url, timeZone: utc, date: Date(timeIntervalSince1970: 1_790_000_000)
        )
        let backup = try LNReaderBackup.read(from: url, timeZone: utc)
        #expect(backup.formatVersion == 2)
        #expect(backup.novels.map(\.path) == ["/novel/one", "/novel/two", "/novel/three"])
        #expect(backup.novels[0].lastRead == LNReaderBackup.LastRead(
            chapterTitle: "Chapter 3", position: 3, progression: 0.25, at: Date(timeIntervalSince1970: 1_790_933_400)
        ))
        #expect(backup.novels[1].lastRead == nil)
        #expect(backup.novels[2].lastRead?.progression == 1)

        // Names are deduplicated and blank ones dropped. Every library novel is also in a category of the export's
        // own, named for its time, never LNReader's Default (id 1), whose restore would replace the user's.
        #expect(backup.categories.map(\.name) == ["Reading", "Empty", "From Reader 2026-09-21 14:13:20"])
        let base: Int64 = 1_790_000_000 * 100_000
        #expect(backup.categories.map(\.id) == [base + 1, base + 2, base + 3])
        #expect(backup.categories.map(\.sort) == [Int(base + 1), Int(base + 2), Int(base + 3)])
        #expect(backup.categories.map(\.novelIDs) == [[base + 1], [], [base + 1, base + 2]])
        #expect(backup.novels.map(\.id) == [base + 1, base + 2, base + 3])

        // Imported back into Reader, the export's own category is passed over.
        let items = backup.importItems()
        #expect(items.map(\.categoryName) == ["Reading", nil, nil])
        #expect(items.map(\.hasMoreCategories) == [false, false, false])
        #expect(items.map(\.inLibrary) == [true, true, false])
    }

    @Test func onlyAnExportsOwnCategoryIsPassedOver() {
        #expect(LNReaderExport.isOwnCategoryName("From Reader 2026-11-07 14:05:09"))
        #expect(!LNReaderExport.isOwnCategoryName("From Reader faves"))
        #expect(!LNReaderExport.isOwnCategoryName("From Reader 2026-11-07"))
        #expect(!LNReaderExport.isOwnCategoryName("From Reader 2026-11-07 14:05:09 old"))
        #expect(!LNReaderExport.isOwnCategoryName("from reader 2026-11-07 14:05:09"))
    }

    @Test func resumesByTitleThenPosition() {
        let chapters = (1...3).map { NovelPluginChapter(name: "Chapter \($0)", path: "/c/\($0)") }
        #expect(NovelPluginChapter.resumeIndex(in: chapters, title: "Chapter 3", position: 1) == 2)
        #expect(NovelPluginChapter.resumeIndex(in: chapters, title: "Gone", position: 2) == 1)
        #expect(NovelPluginChapter.resumeIndex(in: chapters, title: nil, position: 0) == nil)
        #expect(NovelPluginChapter.resumeIndex(in: chapters, title: nil, position: 4) == nil)
        #expect(NovelPluginChapter.resumeIndex(in: [], title: "Chapter 1", position: 1) == nil)
    }

    @Test func exportIDsStartFromItsTime() {
        let base = LNReaderExport.IDBase(date: Date(timeIntervalSince1970: 1_790_000_000))
        #expect(base == LNReaderExport.IDBase(date: Date(timeIntervalSince1970: 1_790_000_000.9)))
        #expect(base.novel == 179_000_000_000_000)
        #expect(base.chapter == 1_790_000_000_000_000)
        // Below 2^53 even far ahead, so JavaScript reads every id exactly.
        let far = LNReaderExport.IDBase(date: .distantFuture)
        #expect(far.chapter + 1_000_000 < 1 << 53)
    }

    @Test func exportWritesLNReaderRows() throws {
        let url = try temp().appendingPathComponent("export.zip")
        try LNReaderExport.write(exportSample(), categories: ["Reading"], to: url, timeZone: utc, date: Date(timeIntervalSince1970: 1_790_000_000))
        let archive = try Archive(url: url, accessMode: .read)
        let novelBase: Int64 = 1_790_000_000 * 100_000, chapterBase: Int64 = 1_790_000_000 * 1_000_000
        func object(_ path: String) throws -> [String: Any] {
            let entry = try #require(archive[path])
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let version = try object("Version.json")
        #expect(version["formatVersion"] as? Int == 2)
        let sections = try #require(version["sections"] as? [String: Bool])
        #expect(sections == ["library": true, "settings": false, "plugins": false, "downloadedFiles": false])
        #expect(archive["NovelAndChapters/"]?.type == .directory)

        let novel = try object("NovelAndChapters/\(novelBase + 1).json")
        #expect(novel["pluginId"] as? String == "boxnovel")
        #expect(novel["inLibrary"] as? Bool == true)
        #expect(novel["isLocal"] as? Bool == false)
        let chapters = try #require(novel["chapters"] as? [[String: Any]])
        #expect(chapters.map { $0["unread"] as? Bool } == [false, false, true, true])
        #expect(chapters.map { $0["id"] as? Int64 } == (1...4).map { chapterBase + $0 })
        #expect(chapters.map { $0["novelId"] as? Int64 } == [Int64](repeating: novelBase + 1, count: 4))
        #expect(novel["id"] as? Int64 == novelBase + 1)
        #expect(chapters[2]["readTime"] as? String == "2026-10-02 09:30:00")
        #expect(chapters[2]["progress"] as? Int == 25)
        #expect(chapters[0]["progress"] as? Int == 100)
        #expect(chapters[3]["progress"] is NSNull)
        #expect(chapters[1]["readTime"] is NSNull)
        // Chapter ids run on across novels, as in LNReader's own table.
        let third = try object("NovelAndChapters/\(novelBase + 3).json")
        #expect((third["chapters"] as? [[String: Any]])?.first?["id"] as? Int64 == chapterBase + 5)
        #expect((third["chapters"] as? [[String: Any]])?.first?["unread"] as? Bool == false)
    }
}
