import Foundation
import Testing
@testable import ReaderCore

@Suite struct NovelTests {
    @Test func chapterFinishesCountTheEndOrReadingStraightOn() {
        var finishes = NovelChapterFinishes()
        #expect(finishes.finished(at: NovelLocation(chapter: 4, progression: 0)) == nil, "opening a chapter finishes nothing")
        #expect(finishes.finished(at: NovelLocation(chapter: 4, progression: 0.6)) == nil)
        #expect(finishes.finished(at: NovelLocation(chapter: 4, progression: 1)) == 4, "read to its end")
        #expect(finishes.finished(at: NovelLocation(chapter: 4, progression: 1)) == nil, "once")
        #expect(finishes.finished(at: NovelLocation(chapter: 5, progression: 0)) == nil, "4 is counted already")
        #expect(finishes.finished(at: NovelLocation(chapter: 6, progression: 0.1)) == 5, "read straight on from 5")
        #expect(finishes.finished(at: NovelLocation(chapter: 2, progression: 1)) == nil, "behind what was counted")
        #expect(finishes.finished(at: NovelLocation(chapter: 9, progression: 0.3)) == nil, "a jump ahead finishes nothing")
        #expect(finishes.furthest == 5)
        #expect(finishes.count(5) == nil)
        #expect(finishes.count(9) == 9, "the reader reporting the book's end")
    }

    @Test func steppingBackFinishesNothing() {
        var finishes = NovelChapterFinishes()
        #expect(finishes.finished(at: NovelLocation(chapter: 50, progression: 0)) == nil)
        #expect(finishes.finished(at: NovelLocation(chapter: 49, progression: 1)) == nil, "Previous opens 49 at its end")
        #expect(finishes.finished(at: NovelLocation(chapter: 49, progression: 1)) == nil, "settling there is not reading it")
        #expect(finishes.finished(at: NovelLocation(chapter: 49, progression: 0.4)) == nil)
        #expect(finishes.finished(at: NovelLocation(chapter: 49, progression: 1)) == 49, "read back down to its end")

        var fresh = NovelChapterFinishes()
        #expect(fresh.finished(at: NovelLocation(chapter: 7, progression: 1)) == nil, "opening at an end finishes nothing")
        #expect(fresh.furthest == nil)

        var backAndOn = NovelChapterFinishes()
        #expect(backAndOn.finished(at: NovelLocation(chapter: 50, progression: 0)) == nil)
        #expect(backAndOn.finished(at: NovelLocation(chapter: 49, progression: 1)) == nil, "Previous")
        #expect(backAndOn.finished(at: NovelLocation(chapter: 50, progression: 0)) == nil, "then Next: 49 was never read")
        #expect(backAndOn.finished(at: NovelLocation(chapter: 51, progression: 0)) == 50, "50 was")
    }

    @Test func aChapterReadStraightOnCountsWhateverItsLength() {
        var finishes = NovelChapterFinishes()
        #expect(finishes.finished(at: NovelLocation(chapter: 3, progression: 0.5)) == nil)
        #expect(finishes.finished(at: NovelLocation(chapter: 4, progression: 0)) == 3)
        #expect(finishes.finished(at: NovelLocation(chapter: 5, progression: 0)) == 4, "one screen long, read and left")
    }

    @Test func locationClampsAndTotals() {
        let location = NovelLocation(chapter: -2, progression: 1.7)
        #expect(location == NovelLocation(chapter: 0, progression: 1))
        #expect(NovelLocation(chapter: 1, progression: .nan).progression == 0)
        #expect(NovelLocation(chapter: 9, progression: 0.5).clamped(chapterCount: 4) == NovelLocation(chapter: 3, progression: 0.5))
        #expect(NovelLocation(chapter: 1, progression: 0.5).total(chapterCount: 4) == 0.375)
        #expect(NovelLocation(chapter: 3, progression: 1).total(chapterCount: 4) == 1)
        #expect(NovelLocation.start.total(chapterCount: 0) == 0)
        #expect(NovelLocation(chapter: 3, progression: 0.9995).isAtEnd(chapterCount: 4))
        #expect(!NovelLocation(chapter: 2, progression: 1).isAtEnd(chapterCount: 4))
    }

    @Test func readingProgressForTheLibrary() {
        #expect(NovelProgress.reading(location: .start, chapterCount: 4, hasBeenRead: false) == .unread)
        #expect(NovelProgress.reading(location: .start, chapterCount: 0, hasBeenRead: true) == .unread)
        #expect(NovelProgress.reading(location: NovelLocation(chapter: 1, progression: 0.5), chapterCount: 4, hasBeenRead: true) == .reading(percent: 38))
        // Only the end of the last chapter finishes a novel; 99% stays "reading" even when rounding would say 100.
        #expect(NovelProgress.reading(location: NovelLocation(chapter: 3, progression: 0.99), chapterCount: 4, hasBeenRead: true) == .reading(percent: 99))
        #expect(NovelProgress.reading(location: NovelLocation(chapter: 3, progression: 1), chapterCount: 4, hasBeenRead: true) == .finished)
    }

    @Test func timeLeft() {
        #expect(NovelProgress.minutesLeft(characters: 0) == 0)
        #expect(NovelProgress.minutesLeft(characters: 10) == 1)
        #expect(NovelProgress.minutesLeft(characters: 1_400 * 7) == 7)
        #expect(NovelProgress.timeLeftText(characters: 0) == nil)
        #expect(NovelProgress.timeLeftText(characters: 1_400 * 7) == "7 min left")
        #expect(NovelProgress.timeLeftText(characters: 1_400 * 65) == "1 hr 5 min left")
        #expect(NovelProgress.timeLeftText(characters: 1_400 * 120) == "2 hr left")
    }

    @Test func manifestRoundTripsAndCountsWhatIsLeft() throws {
        let manifest = NovelManifest(title: "Ashen Tide", author: "Mika", language: "en", chapters: [
            NovelChapter(path: "a.xhtml", title: "One", characters: 1_000),
            NovelChapter(path: "b.xhtml", title: nil, characters: 2_000),
            NovelChapter(path: "c.xhtml", title: "Three", characters: 3_000),
        ])
        let decoded = try NovelManifest.decode(try manifest.encode())
        #expect(decoded == manifest)
        #expect(decoded.version == 1)
        #expect(manifest.charactersLeft(from: .start) == 6_000)
        #expect(manifest.charactersLeft(from: NovelLocation(chapter: 1, progression: 0.5)) == 4_000)
        #expect(manifest.charactersLeft(from: NovelLocation(chapter: 2, progression: 1)) == 0)
        #expect(manifest.charactersLeft(from: NovelLocation(chapter: 9, progression: 0)) == 3_000)
        #expect(NovelManifest(title: "", author: nil, language: nil, chapters: []).charactersLeft(from: .start) == 0)
    }

    @Test func settingsClampLoadAndSave() {
        let defaults = UserDefaults(suiteName: "NovelTests-\(UUID().uuidString)")!
        #expect(NovelReaderSettings.load(from: defaults) == .standard)
        #expect(NovelReaderSettings.standard.size == 18)
        #expect(NovelReaderSettings.standard.paged)
        var settings = NovelReaderSettings(theme: .night, font: .charter, size: 99, spacing: .loose, paged: true)
        #expect(settings.size == 28)
        settings.size = 3
        #expect(settings.clamped().size == 14)
        settings.save(to: defaults)
        #expect(NovelReaderSettings.load(from: defaults) == settings.clamped())
    }

    @Test func stylesheetCarriesTheChoices() {
        let scroll = NovelReaderSettings(theme: .paper, font: .sans, size: 20, spacing: .tight, paged: false).css()
        #expect(scroll.contains("color-scheme: light"))
        #expect(scroll.contains("background: #F3EAD8 !important"))
        #expect(scroll.contains("color: #3B2F22 !important"))
        #expect(scroll.contains("font-size: 20px !important"))
        #expect(scroll.contains("line-height: 1.4 !important"))
        #expect(scroll.contains("padding: 24px 20px 64px !important"))
        #expect(!scroll.contains("column-width"))

        let paged = NovelReaderSettings(theme: .night, font: .serif, size: 18, spacing: .normal, paged: true).css()
        #expect(paged.contains("color-scheme: dark"))
        #expect(paged.contains("column-width: var(--novel-col, var(--novel-vw)) !important"))
        #expect(paged.contains("column-gap: 0 !important"))
        #expect(paged.contains("padding: 0 28px !important"))
        #expect(paged.contains("overflow-y: hidden !important"))
        // In pages the neighbouring chapters each get a page of their own; in scroll the end card follows the text.
        #expect(paged.contains("#novel-start { break-after: column"))
        #expect(paged.contains("#novel-end { break-before: column"))
        #expect(!scroll.contains("break-before: column"))
        #expect(scroll.contains("#novel-start { display: none !important; }"))
        #expect(scroll.contains(".novel-turn .hint { display: none !important; }"))
        #expect(NovelTheme.allCases.count == 10)
        #expect(NovelTheme.black.isDark && !NovelTheme.white.isDark)
        #expect(NovelFont.allCases.map(\.label) == ["New York", "SF Pro", "Charter"])
    }

    /// LNReader's five reader presets (`presetReaderThemes`) come after the design's own five.
    @Test func lnreaderPresets() {
        let lnreader: [NovelTheme] = [.mist, .sepia, .mint, .dusk, .ink]
        #expect(lnreader.map(\.colors) == [
            NovelColors(background: "#f5f5fa", text: "#111111"),
            NovelColors(background: "#F7DFC6", text: "#593100"),
            NovelColors(background: "#dce5e2", text: "#000000"),
            NovelColors(background: "#292832", text: "#CCCCCC"),
            NovelColors(background: "#000000", text: "#B3B3B3"),
        ])
        #expect(lnreader.map(\.isDark) == [false, false, false, true, true])
        #expect([NovelTheme.white, .paper, .quiet, .night, .black].map(\.isDark) == [false, false, true, true, true])
    }

    @Test func colorsNormalize() {
        #expect(NovelColors.normalized("#abc") == "#AABBCC")
        #expect(NovelColors.normalized("12ab9f") == "#12AB9F")
        #expect(NovelColors.normalized("#12345") == nil)
        #expect(NovelColors.normalized("red; } body { x") == nil)
        #expect(NovelColors.normalized("#FFFFFFB3") == nil)
        let fallback = NovelColors(background: "nope", text: "")
        #expect(fallback == NovelTheme.white.colors)
    }

    /// Customize: a colour change makes the pair custom; a preset's own pair picks the preset again; a custom pair can be
    /// saved once and deleted, and the colours stay on show after a delete, as in LNReader.
    @Test func customColorsAndSavedThemes() {
        var settings = NovelReaderSettings(theme: .night)
        #expect(!settings.canSaveTheme && !settings.isSavedTheme)
        settings.setBackground("#203040")
        #expect(settings.custom == NovelColors(background: "#203040", text: NovelTheme.night.foreground))
        #expect(settings.colors.background == "#203040")
        #expect(settings.themeLabel(for: settings.colors) == "Custom")
        #expect(settings.themeChoices.count == 11)
        settings.setText("not a colour")
        #expect(settings.colors.text == NovelTheme.night.foreground)

        let css = settings.css()
        #expect(css.contains("background: #203040 !important"))
        #expect(css.contains("color: #D1D1D6 !important"))
        #expect(css.contains("color-scheme: dark"))

        #expect(settings.canSaveTheme)
        settings.saveTheme()
        settings.saveTheme()
        #expect(settings.savedThemes == [settings.colors])
        #expect(settings.isSavedTheme && !settings.canSaveTheme)
        #expect(settings.themeLabel(for: settings.colors) == "Custom 1")
        #expect(settings.themeChoices.count == 11)

        let saved = settings.colors
        settings.choose(.paper)
        #expect(settings.custom == nil && settings.theme == .paper)
        settings.choose(saved)
        #expect(settings.custom == saved)
        settings.choose(NovelTheme.mint.colors)
        #expect(settings.custom == nil && settings.theme == .mint)

        settings.choose(saved)
        settings.deleteTheme()
        #expect(settings.savedThemes.isEmpty)
        #expect(settings.colors == saved && settings.canSaveTheme)

        // Light text on a light page flips the chrome to light.
        settings.setBackground("#FAFAFA")
        #expect(!settings.colors.isDark)
        #expect(settings.css().contains("color-scheme: light"))
    }

    @Test func savedThemesAreCapped() {
        var settings = NovelReaderSettings()
        for step in 0..<(NovelReaderSettings.savedThemeLimit + 3) {
            settings.setBackground(String(format: "#10%02X10", step))
            settings.saveTheme()
        }
        #expect(settings.savedThemes.count == NovelReaderSettings.savedThemeLimit)
        #expect(settings.savedThemes.first == settings.colors)
    }

    /// Settings saved before custom colours keep their theme, font and size; custom colours and saved themes survive a
    /// save and load.
    @Test func settingsDecodeOlderAndNewer() throws {
        let defaults = UserDefaults(suiteName: "NovelTests-colors-\(UUID().uuidString)")!
        defaults.set(Data(#"{"theme":"quiet","font":"charter","size":21,"spacing":"loose","paged":false}"#.utf8), forKey: NovelReaderSettings.key)
        let older = NovelReaderSettings.load(from: defaults)
        #expect(older == NovelReaderSettings(theme: .quiet, font: .charter, size: 21, spacing: .loose, paged: false))

        defaults.set(Data(#"{"theme":"sunset","size":20}"#.utf8), forKey: NovelReaderSettings.key)
        #expect(NovelReaderSettings.load(from: defaults) == NovelReaderSettings(size: 20))

        var settings = NovelReaderSettings(theme: .dusk)
        settings.setText("#ffcc00")
        settings.saveTheme()
        settings.save(to: defaults)
        let loaded = NovelReaderSettings.load(from: defaults)
        #expect(loaded == settings)
        #expect(loaded.colors == NovelColors(background: "#292832", text: "#FFCC00"))
    }

    @Test func contentTypeStoredValues() {
        #expect(ContentType(stored: "") == .manga)
        #expect(ContentType(stored: "novel") == .novel)
        #expect(ContentType(stored: "junk") == .manga)
        #expect(ContentType.manga.stored == "")
        #expect(ContentType.novel.stored == "novel")
    }

    @Test func importKindsAndWatchedFolderIncludeEPUB() {
        #expect(PageList.kind(forFileName: "Book.EPUB") == .epub)
        #expect(PageList.kind(forFileName: "Book.epub") == .epub)
        #expect(PageList.kind(forFileName: "Book.cbz") == .archive)
        let date = Date(timeIntervalSince1970: 1_000)
        let files = [WatchedFile(name: "novel.epub", size: 1, modified: date), WatchedFile(name: "comic.cbz", size: 1, modified: date)]
        #expect(WatchedFolder.newFiles(files, seen: []).map(\.name) == ["comic.cbz", "novel.epub"])
    }

    @Test func librarySplitsMangaAndNovels() {
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        func chapter(_ id: String, _ type: ContentType, series: String? = nil) -> LibraryChapterInput {
            LibraryChapterInput(id: id, title: id, seriesName: series, addedAt: day, lastReadAt: nil, categoryID: nil,
                                finished: false, onHold: false, contentType: type)
        }
        let chapters = [
            chapter("m", .manga), chapter("n", .novel),
            chapter("v1", .novel, series: "Light"), chapter("v2", .novel, series: "Light"),
            chapter("x1", .novel, series: "Mixed"), chapter("x2", .manga, series: "Mixed"),
        ]
        let saved = [LibrarySavedInput(id: "k", title: "Server Novel", addedAt: day, lastReadAt: nil, categoryID: nil,
                                       source: .komga, lastChapter: 0, chapterCount: 3, onHold: false, contentType: .novel)]
        let all = LibraryCatalog.series(chapters: chapters, saved: saved)
        #expect(all.map(\.contentType) == [.novel, .novel, .manga, .manga, .novel])
        let novels = LibraryCatalog.filtered(all, type: .novel, category: .all, filters: .empty, query: "")
        #expect(novels.map(\.title) == ["Server Novel", "Light", "n"])
        let manga = LibraryCatalog.filtered(all, type: .manga, category: .all, filters: .empty, query: "")
        #expect(manga.map(\.title) == ["Mixed", "m"])
        // With novels switched off there is one library holding both.
        #expect(LibraryCatalog.filtered(all, category: .all, filters: .empty, query: "").count == 5)
        // Search, filters and the category counts stay on the side that is showing.
        #expect(LibraryCatalog.filtered(all, type: .novel, category: .all, filters: .empty, query: "light").map(\.title) == ["Light"])
        #expect(LibraryCatalog.filtered(all, type: .manga, category: .all, filters: .empty, query: "light").isEmpty)
        let unread = LibraryFilters(unread: .include)
        #expect(LibraryCatalog.filtered(all, type: .novel, category: .all, filters: unread, query: "").count == 3)
        let tabs = LibraryCatalog.tabs(series: all, type: .novel, categories: [], filters: .empty, query: "")
        #expect(tabs.first { $0.filter == .all }?.count == 3)
        #expect(LibraryCatalog.arrange(
            chapters: chapters, saved: saved, type: .manga, category: .all, filters: .empty, ordering: .standard, query: ""
        ).count == 2)

        #expect(LibraryScreenState().section == .manga)
        #expect(LibraryScreenState.decode(LibraryScreenState(section: .novel).json())?.section == .novel)
        // A state saved before the switch opens on Manga, unless its Type filter held Novels alone.
        #expect(LibraryScreenState.decode(#"{"filters":{"unread":1}}"#)?.section == .manga)
        #expect(LibraryScreenState.decode(#"{"filters":{"unread":1,"types":["novel"]}}"#)?.section == .novel)
        #expect(LibraryScreenState.decode(#"{"filters":{"types":["manga","novel"]}}"#)?.section == .manga)
        #expect(LibraryScreenState.decode(#"{"filters":{"types":["comic"]}}"#)?.section == .manga)
        // The old Type filter no longer counts as a filter.
        let legacy = LibraryScreenState.decode(#"{"filters":{"unread":1,"types":["novel"]}}"#)
        #expect(legacy?.filters.activeCount == 1)
        #expect(legacy?.filters.summaryLine == "1 filter · Unread")
    }

    @Test func komgaEPUBBooksAndProgression() throws {
        let json = Data(#"{"id":"b1","name":"Vol 1","media":{"pagesCount":0,"mediaType":"application/epub+zip"}}"#.utf8)
        let book = try JSONDecoder().decode(KomgaBook.self, from: json)
        #expect(book.isEPUB)
        #expect(book.fileExtension == "epub")
        let api = KomgaAPI(base: URL(string: "https://host.test/komga")!)
        #expect(api.progression(book: "b1")?.absoluteString == "https://host.test/komga/api/v1/books/b1/progression")
        #expect(api.progression(book: "../x") == nil)

        let chapters = [NovelChapter(path: "OEBPS/a.xhtml", title: "A"), NovelChapter(path: "OEBPS/b.xhtml", title: "B")]
        let body = KomgaAPI.progressionBody(
            href: "OEBPS/b.xhtml", title: "B", location: NovelLocation(chapter: 1, progression: 0.5), chapterCount: 2,
            device: "dev", modified: Date(timeIntervalSince1970: 0)
        )
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(object["modified"] as? String == "1970-01-01T00:00:00.000Z")
        let locator = try #require(object["locator"] as? [String: Any])
        #expect(locator["href"] as? String == "OEBPS/b.xhtml")
        #expect(locator["title"] as? String == "B")
        let locations = try #require(locator["locations"] as? [String: Any])
        #expect(locations["progression"] as? Double == 0.5)
        #expect(locations["totalProgression"] as? Double == 0.75)
        #expect(KomgaAPI.location(from: body, chapters: chapters) == NovelLocation(chapter: 1, progression: 0.5))
        let relative = Data(#"{"locator":{"href":"b.xhtml","locations":{"progression":0.25}}}"#.utf8)
        #expect(KomgaAPI.location(from: relative, chapters: chapters) == NovelLocation(chapter: 1, progression: 0.25))
        #expect(KomgaAPI.location(from: Data("{}".utf8), chapters: chapters) == nil)
    }

    @Test func opdsEPUBAcquisitions() {
        let link = OPDSAcquisition(url: URL(string: "https://host.test/book.epub")!, mimeType: "application/epub+zip")
        #expect(link.kind == .epub)
        #expect(link.fileExtension == "epub")
        #expect(OPDSAcquisition(url: URL(string: "https://host.test/book.epub")!, mimeType: "application/octet-stream").kind == .epub)
        #expect(OPDSAcquisition(url: URL(string: "https://host.test/book.cbz")!, mimeType: "application/octet-stream").kind == .archive)
    }

    @Test func backupKeepsTheContentType() throws {
        let comic = BackupComic(
            id: UUID().uuidString, title: "Novel", pageCount: 12, coverFileName: "cover.jpg", sourceRaw: "epub",
            addedAt: Date(timeIntervalSince1970: 1000), lastReadAt: nil, lastPage: 2, modeRaw: "", categoryID: nil,
            contentTypeRaw: "novel", lastProgression: 0.5
        )
        let backup = Backup(categories: [], comics: [comic], settings: BackupSettings())
        let decoded = try Backup.decode(try backup.encode())
        #expect(decoded.comics[0].contentTypeRaw == "novel")
        #expect(decoded.comics[0].lastProgression == 0.5)
        let old = Data(#"{"version":1,"createdAt":"2024-01-01T00:00:00Z","categories":[],"comics":[],"settings":{}}"#.utf8)
        #expect(try Backup.decode(old).comics.isEmpty)
    }
}
