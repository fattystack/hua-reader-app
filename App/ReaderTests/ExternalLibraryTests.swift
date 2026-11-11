@testable import Reader
import ReaderCore
import SwiftData
import XCTest

@MainActor
final class ExternalLibraryTests: XCTestCase {
    private let pkg = "eu.kanade.tachiyomi.extension.en.librarytest"

    private func series(_ url: String = "/series/a", title: String = "A", memo: ExternalMemo? = nil) -> ExternalSeries {
        ExternalSeries(title: title, thumbnail_url: "https://x.test/\(title).png", url: url, memo: memo)
    }

    private func container(at url: URL? = nil) throws -> ModelContainer {
        let config = url.map { ModelConfiguration(url: $0) } ?? ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: SavedSeries.self, CategoryRecord.self, ComicRecord.self, configurations: config)
    }

    func testAddSavesTheSeriesAndFindsItAgain() throws {
        let context = ModelContext(try container())
        let entry = SavedSeries.addExternal(context, pkg: pkg, source: 2, series: series(), chapterCount: 12)

        XCTAssertTrue(entry.inLibrary)
        XCTAssertTrue(entry.isExternal)
        XCTAssertNil(entry.serverID)
        XCTAssertEqual(entry.chapterCount, 12)
        XCTAssertEqual(SavedSeries.findExternal(context, pkg: pkg, source: 2, url: "/series/a"), entry)
        XCTAssertNil(SavedSeries.findExternal(context, pkg: pkg, source: 1, url: "/series/a"), "another source in the package is another series")
        XCTAssertNil(SavedSeries.findExternal(context, pkg: "other", source: 2, url: "/series/a"))
    }

    func testRemovingASeriesThatWasNeverReadDeletesIt() throws {
        let context = ModelContext(try container())
        let entry = SavedSeries.addExternal(context, pkg: pkg, source: 0, series: series())
        entry.removeFromLibrary(context)

        XCTAssertNil(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/a"))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedSeries>()), 0)
    }

    func testRemovingASeriesWithHistoryKeepsTheRecordAndAddingBringsItBack() throws {
        let context = ModelContext(try container())
        let entry = SavedSeries.addExternal(context, pkg: pkg, source: 0, series: series())
        entry.lastReadAt = .now
        entry.removeFromLibrary(context)

        XCTAssertFalse(entry.inLibrary)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedSeries>()), 1)

        let again = SavedSeries.addExternal(context, pkg: pkg, source: 0, series: series())
        XCTAssertEqual(again, entry, "re-adding reuses the record instead of making a second one")
        XCTAssertTrue(again.inLibrary)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedSeries>()), 1)
    }

    func testReadingSavesTheChapterAndPageForContinue() throws {
        let context = ModelContext(try container())
        SavedSeries.recordExternalRead(
            context, pkg: pkg, source: 0, series: series(), chapter: "Chapter 2", chapterID: "/c/2",
            position: 2, chapterCount: 5, page: 3, pageCount: 10
        )

        let entry = try XCTUnwrap(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/a"))
        XCTAssertFalse(entry.inLibrary, "reading alone does not add the series to the Library")
        XCTAssertNotNil(entry.externalRoute, "History can open it again")
        XCTAssertEqual(entry.externalLastRead, LastReadChapter(title: "Chapter 2", position: 2, finished: false))
        XCTAssertEqual(entry.lastPage, 3)

        SavedSeries.recordExternalRead(
            context, pkg: pkg, source: 0, series: series(), chapter: "Chapter 2", chapterID: "/c/2",
            position: 2, chapterCount: 5, page: 9, pageCount: 10
        )
        XCTAssertEqual(entry.externalLastRead?.finished, true, "the last page finishes the chapter")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedSeries>()), 1)

        let added = SavedSeries.addExternal(context, pkg: pkg, source: 0, series: series())
        XCTAssertEqual(added.externalLastRead?.title, "Chapter 2", "adding to the Library keeps the progress")
    }

    /// Reading chapter 877 used to mark 876 and everything before it read. Only the chapter read is marked now.
    func testReadingAChapterMarksOnlyThatChapter() throws {
        let context = ModelContext(try container())
        SavedSeries.recordExternalRead(
            context, pkg: pkg, source: 0, series: series(), chapter: "Chapter 877", chapterID: "/c/877",
            position: 877, chapterCount: 880, page: 0, pageCount: 22
        )
        let entry = try XCTUnwrap(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/a"))
        XCTAssertEqual(entry.externalChapterLog.status(of: "/c/877").position?.text, "Page 1 of 22")
        XCTAssertEqual(entry.externalChapterLog.status(of: "/c/876"), .unread)

        SavedSeries.recordExternalRead(
            context, pkg: pkg, source: 0, series: series(), chapter: "Chapter 877", chapterID: "/c/877",
            position: 877, chapterCount: 880, page: 21, pageCount: 22
        )
        XCTAssertEqual(entry.externalChapterLog.status(of: "/c/877").read, .read)
        XCTAssertEqual(entry.externalChapterLog.status(of: "/c/876"), .unread)
        XCTAssertEqual(entry.readChapterIDs, ["/c/877"])
        XCTAssertNil(entry.chapterPagesData, "a finished chapter keeps no page")

        // A downloaded copy shown while offline has no id the source knows: Continue moves, the log does not.
        SavedSeries.recordExternalRead(
            context, pkg: pkg, source: 0, series: series(), chapter: "Chapter 5", chapterID: nil,
            position: 5, chapterCount: 880, page: 2, pageCount: 10
        )
        XCTAssertEqual(entry.externalLastRead?.title, "Chapter 5")
        XCTAssertEqual(entry.readChapterIDs, ["/c/877"])
        XCTAssertNil(entry.chapterPagesData)
    }

    func testMarkingReadTouchesOnlyThoseChaptersAndMovesContinueOn() throws {
        let context = ModelContext(try container())
        func chapter(_ number: Int) -> ExternalChapter {
            ExternalChapter(name: "Chapter \(number)", url: "/c/\(number)", date_upload: 0, scanlator: "")
        }
        SavedSeries.recordExternalRead(
            context, pkg: pkg, source: 0, series: series(), chapter: "Chapter 3", chapterID: "/c/3",
            position: 3, chapterCount: 5, page: 4, pageCount: 10
        )
        let entry = try XCTUnwrap(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/a"))
        XCTAssertEqual(entry.externalLastRead?.finished, false)

        SavedSeries.markExternalRead(context, pkg: pkg, source: 0, series: series(), chapters: [chapter(1), chapter(3)], chapterCount: 5)
        XCTAssertEqual(entry.readChapterIDs, ["/c/1", "/c/3"])
        XCTAssertNil(entry.chapterPagesData, "chapter 3 is no longer part way")
        XCTAssertEqual(entry.externalChapterLog.status(of: "/c/2"), .unread)
        XCTAssertEqual(entry.externalLastRead?.finished, true, "the chapter read last was marked, so Continue moves on")

        // Marking a series nobody opened makes its record, outside the Library and out of History.
        SavedSeries.markExternalRead(context, pkg: pkg, source: 0, series: series("/series/b"), chapters: [chapter(1)], chapterCount: 5)
        let other = try XCTUnwrap(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/b"))
        XCTAssertFalse(other.inLibrary)
        XCTAssertNil(other.lastReadAt)
        XCTAssertEqual(other.readChapterIDs, ["/c/1"])
    }

    func testRemovingASeriesWithChaptersMarkedReadKeepsThem() throws {
        let context = ModelContext(try container())
        let entry = SavedSeries.addExternal(context, pkg: pkg, source: 0, series: series())
        let chapter = ExternalChapter(name: "Chapter 1", url: "/c/1", date_upload: 0, scanlator: "")
        SavedSeries.markExternalRead(context, pkg: pkg, source: 0, series: series(), chapters: [chapter], chapterCount: 3)
        entry.removeFromLibrary(context)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedSeries>()), 1)
        XCTAssertFalse(entry.inLibrary)
        XCTAssertEqual(entry.readChapterIDs, ["/c/1"])

        entry.clearExternalChapterLog()
        XCTAssertTrue(entry.externalChapterLog.isEmpty)
    }

    func testChapterLogSurvivesRelaunch() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "chapters-\(UUID().uuidString).store")
        defer { for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: file.path + suffix) } }
        do {
            let context = ModelContext(try container(at: file))
            SavedSeries.recordExternalRead(
                context, pkg: pkg, source: 0, series: series(), chapter: "Chapter 1", chapterID: "/c/1",
                position: 1, chapterCount: 3, page: 9, pageCount: 10
            )
            SavedSeries.recordExternalRead(
                context, pkg: pkg, source: 0, series: series(), chapter: "Chapter 2", chapterID: "/c/2",
                position: 2, chapterCount: 3, page: 4, pageCount: 12
            )
        }
        let reopened = ModelContext(try container(at: file))
        let entry = try XCTUnwrap(SavedSeries.findExternal(reopened, pkg: pkg, source: 0, url: "/series/a"))
        XCTAssertEqual(entry.externalChapterLog.status(of: "/c/1").read, .read)
        XCTAssertEqual(entry.externalChapterLog.status(of: "/c/2").position, ChapterPagePosition(page: 4, count: 12))
        XCTAssertEqual(entry.externalChapterLog.status(of: "/c/3"), .unread)
    }

    func testCategoryIsStoredAndClearedOnReAdd() throws {
        let context = ModelContext(try container())
        let id = UUID().uuidString
        let entry = SavedSeries.addExternal(context, pkg: pkg, source: 0, series: series(), categoryID: id)
        XCTAssertEqual(entry.categoryID, id)

        entry.lastReadAt = .now
        entry.removeFromLibrary(context)
        XCTAssertNil(SavedSeries.addExternal(context, pkg: pkg, source: 0, series: series()).categoryID)
    }

    func testRefreshKeepsTheMemoAndUpdatesTitleAndCover() throws {
        let context = ModelContext(try container())
        let entry = SavedSeries.addExternal(context, pkg: pkg, source: 0, series: series(title: "Old"))
        let memo = ExternalMemo.obj(["id": .num(7), "tags": .arr([.str("a"), .null]), "ok": .bool(true)])
        var fresh = series(title: "New", memo: memo)
        fresh.thumbnail_url = "https://x.test/new.png"
        entry.refreshExternal(fresh, chapterCount: 40)

        XCTAssertEqual(entry.title, "New")
        XCTAssertEqual(entry.thumbnailURL, "https://x.test/new.png")
        XCTAssertEqual(entry.chapterCount, 40)
        XCTAssertEqual(entry.externalRoute?.series.memo, memo, "the source needs its memo back untouched")
    }

    func testRefreshWithAnUnchangedSeriesLeavesTheEntryAlone() throws {
        let context = ModelContext(try container())
        let s = series(memo: .obj(["a": .num(1), "b": .num(2), "c": .num(3)]))
        let entry = SavedSeries.addExternal(context, pkg: pkg, source: 0, series: s, chapterCount: 5)
        let stored = entry.externalSeries
        entry.refreshExternal(s, chapterCount: 5)
        XCTAssertEqual(entry.externalSeries, stored, "a dictionary memo must encode the same way every time")
    }

    func testAnswerKeepsTheAddressItWasAskedWithAndBlankDetailsKeepTheKnownOnes() {
        var known = series(title: "Known")
        known.author = "Author"
        known.description = "About it"
        known.status = 1
        let memo = ExternalMemo.obj(["id": .num(7)])
        // A details page with no address, title or cover, as many sources' are.
        let answer = ExternalSeries(title: "  ", author: "", description: "Newer summary", genre: "Action", status: 0, memo: memo)

        let merged = known.updated(with: answer)

        XCTAssertEqual(merged.url, "/series/a", "the entry, its saved page and its downloads are found by this address")
        XCTAssertEqual(merged.title, "Known")
        XCTAssertEqual(merged.thumbnail_url, "https://x.test/Known.png")
        XCTAssertEqual(merged.author, "Author")
        XCTAssertEqual(merged.description, "Newer summary")
        XCTAssertEqual(merged.genre, "Action")
        XCTAssertEqual(merged.status, 1, "0 is unknown")
        XCTAssertEqual(merged.memo, memo, "the source's memo is the answer's")
    }

    func testAnswerWithDetailsReplacesTheKnownOnesButNotTheAddress() {
        var answer = series("https://site.test/series/a", title: "Renamed")
        answer.status = 2
        let merged = series().updated(with: answer)

        XCTAssertEqual(merged.url, "/series/a")
        XCTAssertEqual(merged.title, "Renamed")
        XCTAssertEqual(merged.thumbnail_url, "https://x.test/Renamed.png")
        XCTAssertEqual(merged.status, 2)
    }

    func testRefreshFromAnAnswerWithNoTitleKeepsTheEntryFindable() throws {
        let context = ModelContext(try container())
        let entry = SavedSeries.addExternal(context, pkg: pkg, source: 0, series: series(title: "Kept"), chapterCount: 3)
        entry.refreshExternal(series(title: "Kept").updated(with: ExternalSeries()), chapterCount: 4, refreshed: true)

        XCTAssertEqual(entry.title, "Kept")
        XCTAssertEqual(entry.thumbnailURL, "https://x.test/Kept.png")
        XCTAssertEqual(entry.chapterCount, 4)
        XCTAssertEqual(entry.externalRoute?.series.url, "/series/a", "the next refresh asks for the same series")
        XCTAssertEqual(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/a"), entry)
    }

    func testRouteGoesByTheEntrysAddressWhenAnOlderAnswerStoredAnother() throws {
        let context = ModelContext(try container())
        let entry = SavedSeries.addExternal(context, pkg: pkg, source: 0, series: series(), chapterCount: 3)
        // What an answer without an address used to leave behind.
        entry.externalSeries = try JSONEncoder().encode(series("", title: "A"))

        XCTAssertEqual(entry.externalRoute?.series.url, "/series/a")
        XCTAssertEqual(entry.externalRoute?.series.title, "A")
    }

    func testRouteIsNilForNonExternalOrUnreadableEntries() throws {
        let plain = SavedSeries(serverID: UUID(), seriesID: "s", title: "T", thumbnailURL: nil)
        XCTAssertNil(plain.externalRoute)
        XCTAssertFalse(plain.isExternal)

        let broken = SavedSeries(serverID: UUID(), seriesID: "s", title: "T", thumbnailURL: nil)
        broken.externalPkg = pkg
        broken.externalSeries = Data("not json".utf8)
        XCTAssertNil(broken.externalRoute)
    }

    func testSavedSeriesOpensAfterRelaunch() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "library-\(UUID().uuidString).store")
        defer { for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: file.path + suffix) } }
        let memo = ExternalMemo.obj(["slug": .str("a-series")])
        let original = series(memo: memo)

        do {
            let context = ModelContext(try container(at: file))
            SavedSeries.addExternal(context, pkg: pkg, source: 3, series: original, chapterCount: 9, categoryID: "cat")
        }

        let reopened = ModelContext(try container(at: file))
        let entry = try XCTUnwrap(SavedSeries.findExternal(reopened, pkg: pkg, source: 3, url: "/series/a"))
        XCTAssertTrue(entry.inLibrary)
        XCTAssertEqual(entry.categoryID, "cat")
        XCTAssertEqual(entry.externalRoute, ExternalSeriesRoute(pkg: pkg, source: 3, series: original))
    }

    func testEntriesAreKeyedByPackageSourceAndUrl() throws {
        let context = ModelContext(try container())
        SavedSeries.addExternal(context, pkg: pkg, source: 0, series: series("/series/a"))
        SavedSeries.addExternal(context, pkg: pkg, source: 1, series: series("/series/a"))
        let all = try context.fetch(FetchDescriptor<SavedSeries>())
        let byKey = all.externalByKey

        XCTAssertEqual(byKey.count, 2)
        XCTAssertNotNil(byKey[SavedSeries.externalKey(pkg: pkg, source: 1, url: "/series/a")])
        XCTAssertNil(byKey[SavedSeries.externalKey(pkg: pkg, source: 2, url: "/series/a")])
    }

    func testControllerAddsStraightAwayWithoutCategoriesAndAsksWhenThereAreSome() throws {
        let context = ModelContext(try container())
        let controller = ExternalLibraryController()

        controller.add(series("/series/a"), pkg: pkg, source: 0, context: context)
        XCTAssertNil(controller.pending)
        XCTAssertEqual(controller.toast, "Added to Library")
        XCTAssertNotNil(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/a"))

        let category = CategoryRecord(name: "Reading")
        context.insert(category)
        controller.toast = nil
        controller.add(series("/series/b"), pkg: pkg, source: 0, context: context)
        XCTAssertNotNil(controller.pending, "with categories it asks first")
        XCTAssertNil(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/b"))

        controller.confirm(try XCTUnwrap(controller.pending), category: category.id.uuidString, context: context)
        let entry = try XCTUnwrap(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/b"))
        XCTAssertEqual(entry.categoryID, category.id.uuidString)
    }

    func testHoldAddsAtOnceWithoutCategoriesAndRemovesWithoutAsking() throws {
        let context = ModelContext(try container())
        let controller = ExternalLibraryController()

        controller.toggle(series("/series/a"), pkg: pkg, source: 0, saved: nil, context: context)
        XCTAssertNil(controller.pending, "no categories, nothing to ask")
        XCTAssertEqual(controller.toast, "Added to Library")
        let entry = try XCTUnwrap(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/a"))
        XCTAssertTrue(entry.inLibrary)
        XCTAssertNil(entry.categoryID)

        context.insert(CategoryRecord(name: "Reading"))
        controller.toggle(series("/series/a"), pkg: pkg, source: 0, saved: entry, context: context)
        XCTAssertNil(controller.pending, "taking a series out never asks, even with categories")
        XCTAssertEqual(controller.toast, "Removed from Library")
        XCTAssertNil(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/a"), "never read, so nothing is kept")
    }

    func testHoldAsksForACategoryWhenThereAreSome() throws {
        let context = ModelContext(try container())
        let controller = ExternalLibraryController()
        let category = CategoryRecord(name: "Reading")
        context.insert(category)

        controller.toggle(series("/series/a"), pkg: pkg, source: 0, saved: nil, context: context)
        let pending = try XCTUnwrap(controller.pending, "with categories a hold opens the same dialog as the series page")
        XCTAssertEqual(pending.title, "A")
        XCTAssertNil(controller.toast)
        XCTAssertNil(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/a"), "nothing is saved until Add")

        controller.confirm(pending, category: category.id.uuidString, context: context)
        controller.closeDialog()
        XCTAssertNil(controller.pending)
        XCTAssertEqual(controller.toast, "Added to Library")
        let entry = try XCTUnwrap(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/a"))
        XCTAssertTrue(entry.inLibrary)
        XCTAssertEqual(entry.categoryID, category.id.uuidString)

        // Cancel only closes the dialog.
        controller.toggle(series("/series/b"), pkg: pkg, source: 0, saved: nil, context: context)
        XCTAssertNotNil(controller.pending)
        controller.closeDialog()
        XCTAssertNil(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/b"))
    }

    func testHoldTogglesANovelPluginNovel() throws {
        let context = ModelContext(try container())
        let controller = ExternalLibraryController()
        let novel = NovelPluginNovel(name: "N", path: "/novel/n", cover: "https://x.test/n.png")

        controller.toggleNovel(novel, pluginID: "plug", saved: nil, context: context)
        XCTAssertEqual(controller.toast, "Added to Library")
        let entry = try XCTUnwrap(SavedSeries.findNovelPlugin(context, pluginID: "plug", path: "/novel/n"))
        XCTAssertTrue(entry.inLibrary)
        XCTAssertEqual(entry.contentType, .novel)
        XCTAssertEqual(entry.thumbnailURL, "https://x.test/n.png")

        controller.toggleNovel(novel, pluginID: "plug", saved: entry, context: context)
        XCTAssertEqual(controller.toast, "Removed from Library")
        XCTAssertNil(SavedSeries.findNovelPlugin(context, pluginID: "plug", path: "/novel/n"), "never read, so nothing is kept")
    }

    func testHoldOnANovelAsksForACategoryWhenThereAreSome() throws {
        let context = ModelContext(try container())
        let controller = ExternalLibraryController()
        let category = CategoryRecord(name: "Novels")
        context.insert(category)
        let novel = NovelPluginNovel(name: "N", path: "/novel/n", cover: "https://x.test/n.png")

        controller.toggleNovel(novel, pluginID: "plug", saved: nil, context: context)
        let pending = try XCTUnwrap(controller.pending)
        XCTAssertEqual(pending.title, "N")
        XCTAssertNil(SavedSeries.findNovelPlugin(context, pluginID: "plug", path: "/novel/n"))

        controller.closeDialog()
        controller.addNovel(novel, pluginID: "plug", chapterCount: 7, context: context) // the novel's page
        controller.confirm(try XCTUnwrap(controller.pending), category: category.id.uuidString, context: context)
        let entry = try XCTUnwrap(SavedSeries.findNovelPlugin(context, pluginID: "plug", path: "/novel/n"))
        XCTAssertTrue(entry.inLibrary)
        XCTAssertEqual(entry.categoryID, category.id.uuidString)
        XCTAssertEqual(entry.chapterCount, 7)
    }
}
