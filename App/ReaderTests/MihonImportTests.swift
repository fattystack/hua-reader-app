@testable import Reader
import ReaderCore
import SwiftData
import XCTest

@MainActor
final class MihonImportTests: XCTestCase {
    private let sourceID: Int64 = 2_499_283_573_021_220_255
    private let missingID: Int64 = 42
    private let installed = MihonInstalledSource(pkg: "eu.kanade.tachiyomi.extension.all.mangadex", index: 1, name: "MangaDex", lang: "en")

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: SavedSeries.self, CategoryRecord.self, ComicRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func backup() -> MihonBackup {
        MihonBackup(
            manga: [
                MihonBackup.Manga(
                    source: sourceID, url: "/title/1", title: "One", author: "Author", genres: ["Action", "Drama"],
                    thumbnailURL: "https://x.test/1.jpg", dateAdded: Date(timeIntervalSince1970: 1_000), categories: [2],
                    chapters: [
                        MihonBackup.Chapter(url: "/c/2", name: "Chapter 2", lastPageRead: 4, sourceOrder: 0),
                        MihonBackup.Chapter(url: "/c/1", name: "Chapter 1", read: true, sourceOrder: 1),
                    ],
                    history: [MihonBackup.History(url: "/c/2", lastRead: Date(timeIntervalSince1970: 5_000))]
                ),
                MihonBackup.Manga(source: missingID, url: "/elsewhere", title: "Elsewhere"),
            ],
            categories: [MihonBackup.Category(name: "Reading", order: 2)],
            sources: [MihonBackup.Source(id: sourceID, name: "MangaDex"), MihonBackup.Source(id: missingID, name: "Gone Scans")]
        )
    }

    private func run(_ backup: MihonBackup, in context: ModelContext) async throws -> MihonImportSummary {
        try await MihonImport.apply(
            backup.importItems(), matches: [sourceID: installed], names: backup.sourceNames, context: context
        ) { _, _ in }
    }

    func testImportAddsTheSeriesWithItsReadingState() async throws {
        let context = ModelContext(try container())
        let summary = try await run(backup(), in: context)

        XCTAssertEqual(summary.added, 1)
        XCTAssertEqual(summary.missing, ["Gone Scans": 1])
        let entry = try XCTUnwrap(SavedSeries.findExternal(context, pkg: installed.pkg, source: 1, url: "/title/1"))
        XCTAssertTrue(entry.inLibrary)
        XCTAssertNil(entry.serverID)
        XCTAssertEqual(entry.addedAt, Date(timeIntervalSince1970: 1_000))
        XCTAssertEqual(entry.chapterCount, 2)
        XCTAssertEqual(entry.readChapterIDs, ["/c/1"])
        XCTAssertEqual(entry.lastChapterTitle, "Chapter 2")
        XCTAssertEqual(entry.lastChapter, 2, "newest in the source's list, so last in reading order")
        XCTAssertEqual(entry.lastPage, 4)
        XCTAssertEqual(entry.lastProgression, 0)
        XCTAssertEqual(entry.lastReadAt, Date(timeIntervalSince1970: 5_000))

        let route = try XCTUnwrap(entry.externalRoute, "the series opens from its extension")
        XCTAssertEqual(route.series.title, "One")
        XCTAssertEqual(route.series.author, "Author")
        XCTAssertEqual(route.series.genre, "Action, Drama")
        XCTAssertEqual(route.series.thumbnail_url, "https://x.test/1.jpg")

        let categories = try context.fetch(FetchDescriptor<CategoryRecord>())
        XCTAssertEqual(categories.map(\.name), ["Reading"])
        XCTAssertEqual(entry.categoryID, categories.first?.id.uuidString)
    }

    func testImportingAgainChangesNothing() async throws {
        let context = ModelContext(try container())
        _ = try await run(backup(), in: context)
        let again = try await run(backup(), in: context)

        XCTAssertEqual(again.added, 0)
        XCTAssertEqual(again.unchanged, 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedSeries>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<CategoryRecord>()), 1, "the category is found by name, not made twice")
    }

    func testAnExistingCategoryWithTheSameNameIsUsed() async throws {
        let context = ModelContext(try container())
        let mine = CategoryRecord(name: "reading")
        context.insert(mine)
        _ = try await run(backup(), in: context)

        let entry = try XCTUnwrap(SavedSeries.findExternal(context, pkg: installed.pkg, source: 1, url: "/title/1"))
        XCTAssertEqual(entry.categoryID, mine.id.uuidString)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<CategoryRecord>()), 1)
    }

    func testNewerProgressHereIsKeptAndReadChaptersAreAdded() async throws {
        let context = ModelContext(try container())
        let series = ExternalSeries(title: "Mine", url: "/title/1")
        let entry = SavedSeries.addExternal(context, pkg: installed.pkg, source: 1, series: series, chapterCount: 9)
        entry.lastChapterTitle = "Chapter 9"
        entry.lastReadAt = Date(timeIntervalSince1970: 9_000)
        var log = entry.externalChapterLog
        log.markRead(["/c/9"])
        entry.externalChapterLog = log

        let summary = try await run(backup(), in: context)

        XCTAssertEqual(summary.updated, 1)
        XCTAssertEqual(entry.title, "Mine", "the copy the source gave is kept")
        XCTAssertEqual(entry.chapterCount, 9)
        XCTAssertEqual(entry.lastChapterTitle, "Chapter 9", "the backup's progress is older")
        XCTAssertEqual(entry.lastReadAt, Date(timeIntervalSince1970: 9_000))
        XCTAssertEqual(entry.readChapterIDs, ["/c/1", "/c/9"])
    }

    func testASeriesOnlyInHistoryStaysOutOfTheLibrary() async throws {
        let context = ModelContext(try container())
        var onlyRead = backup()
        onlyRead.manga[0].favorite = false
        let summary = try await run(onlyRead, in: context)

        XCTAssertEqual(summary.added, 0)
        XCTAssertEqual(summary.history, 1)
        let entry = try XCTUnwrap(SavedSeries.findExternal(context, pkg: installed.pkg, source: 1, url: "/title/1"))
        XCTAssertFalse(entry.inLibrary)
        XCTAssertNil(entry.categoryID)
        XCTAssertEqual(entry.lastReadAt, Date(timeIntervalSince1970: 5_000))
    }

    func testReadMarksWithoutHistoryOnlyReachASeriesAlreadyHere() async throws {
        let context = ModelContext(try container())
        var marked = backup()
        marked.manga[0].favorite = false
        marked.manga[0].history = []

        let first = try await run(marked, in: context)
        XCTAssertEqual(first.history, 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedSeries>()), 0, "nothing would show a new entry")

        let entry = SavedSeries.addExternal(context, pkg: installed.pkg, source: 1, series: ExternalSeries(title: "One", url: "/title/1"))
        let second = try await run(marked, in: context)
        XCTAssertEqual(second.updated, 1)
        XCTAssertEqual(entry.readChapterIDs, ["/c/1"])
        XCTAssertTrue(entry.inLibrary, "it stays in the Library")
    }
}
