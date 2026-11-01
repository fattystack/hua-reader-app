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
            context, pkg: pkg, source: 0, series: series(), chapter: "Chapter 2", position: 2, chapterCount: 5, page: 3, pageCount: 10
        )

        let entry = try XCTUnwrap(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/a"))
        XCTAssertFalse(entry.inLibrary, "reading alone does not add the series to the Library")
        XCTAssertNotNil(entry.externalRoute, "History can open it again")
        XCTAssertEqual(entry.externalLastRead, LastReadChapter(title: "Chapter 2", position: 2, finished: false))
        XCTAssertEqual(entry.lastPage, 3)

        SavedSeries.recordExternalRead(
            context, pkg: pkg, source: 0, series: series(), chapter: "Chapter 2", position: 2, chapterCount: 5, page: 9, pageCount: 10
        )
        XCTAssertEqual(entry.externalLastRead?.finished, true, "the last page finishes the chapter")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedSeries>()), 1)

        let added = SavedSeries.addExternal(context, pkg: pkg, source: 0, series: series())
        XCTAssertEqual(added.externalLastRead?.title, "Chapter 2", "adding to the Library keeps the progress")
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

    func testHoldTogglesWithoutAskingForACategory() throws {
        let context = ModelContext(try container())
        let controller = ExternalLibraryController()
        context.insert(CategoryRecord(name: "Reading"))

        controller.toggle(series("/series/a"), pkg: pkg, source: 0, saved: nil, context: context)
        XCTAssertNil(controller.pending, "a hold never asks, even with categories")
        XCTAssertEqual(controller.toast, "Added to Library")
        let entry = try XCTUnwrap(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/a"))
        XCTAssertTrue(entry.inLibrary)
        XCTAssertNil(entry.categoryID)

        controller.toggle(series("/series/a"), pkg: pkg, source: 0, saved: entry, context: context)
        XCTAssertEqual(controller.toast, "Removed from Library")
        XCTAssertNil(SavedSeries.findExternal(context, pkg: pkg, source: 0, url: "/series/a"), "never read, so nothing is kept")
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
}
