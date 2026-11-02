import Foundation
import Testing
@testable import ReaderCore

@Suite struct LibrarySeriesTests {
    private let day = Date(timeIntervalSince1970: 1_700_000_000)

    private func chapter(
        _ id: String, _ title: String, series: String? = nil, category: String? = nil,
        finished: Bool = false, read: TimeInterval? = nil, added: TimeInterval = 0, onHold: Bool = false
    ) -> LibraryChapterInput {
        LibraryChapterInput(
            id: id, title: title, seriesName: series, addedAt: day.addingTimeInterval(added),
            lastReadAt: read.map { day.addingTimeInterval($0) }, categoryID: category,
            finished: finished, onHold: onHold
        )
    }

    private func saved(
        _ id: String, _ title: String, _ source: LibrarySourceKind, chapters: Int, reached: Int = 0,
        read: TimeInterval? = nil, category: String? = nil, onHold: Bool = false, also: [String] = []
    ) -> LibrarySavedInput {
        LibrarySavedInput(
            id: id, title: title, alternativeTitles: also, addedAt: day, lastReadAt: read.map { day.addingTimeInterval($0) },
            categoryID: category, source: source, lastChapter: reached, chapterCount: chapters, onHold: onHold
        )
    }

    @Test func oneGridGroupsLocalChaptersAndFoldsDownloadsIntoSavedSeries() {
        let chapters = [
            chapter("a", "Vol 2", series: "Ashen Tide", finished: true, read: 10),
            chapter("b", "Vol 10", series: "Ashen Tide"),
            chapter("c", "Vol 1", series: "Ashen Tide", finished: true, read: 5),
            chapter("d", "Loose File"),
        ]
        let saved = [
            saved("k", "Ashen Tide", .komga, chapters: 48, reached: 46, read: 20),
            saved("e", "Hollow Crown", .external, chapters: 22, reached: 17, read: 8),
            saved("v", "Glass Garden", .kavita, chapters: 64),
        ]
        let series = LibraryCatalog.series(chapters: chapters + [chapter("z", "Notes", series: " ")], saved: saved)
        #expect(series.map(\.title) == ["Ashen Tide", "Hollow Crown", "Glass Garden", "Loose File", "Notes"])
        let ashen = series[0]
        #expect(ashen.origin == .saved("k"))
        #expect(ashen.chapterIDs == ["c", "a", "b"])
        #expect(ashen.downloaded == 3)
        #expect(ashen.total == 48)
        #expect(ashen.unread == 2)
        #expect(ashen.read == 46)
        #expect(ashen.badge == ChapterBadge(unread: 2, total: 48))
        #expect(ashen.listStatus == "Ch. 46 of 48 · 2 unread")
        #expect(ashen.status == .reading)
        #expect(ashen.sourceDetail == "Komga · 3 downloaded")
        #expect(series[1].downloaded == 0)
        #expect(series[1].sourceDetail == "External")
        #expect(series[1].badge == ChapterBadge(unread: 5, total: 22))
        #expect(series[2].status == .planToRead)
        #expect(series[2].listStatus == "64 chapters · not started")
        #expect(series[2].badge == ChapterBadge(unread: 64, total: 64))
        #expect(series[3].origin == .comic("d"))
        #expect(series[3].downloaded == 1)
        #expect(series[3].source == .device)
    }

    @Test func localChapterProgressCountsUnfinishedFiles() {
        let open = chapter("1", "Only", read: 3)
        let done = chapter("2", "Only", finished: true, read: 4)
        let fresh = chapter("3", "Only")
        let series = LibraryCatalog.series(chapters: [open, done, fresh], saved: [])
        #expect(series.map(\.origin) == [.comic("1"), .comic("2"), .comic("3")])
        #expect(series[0].status == .reading)
        #expect(series[0].badge == ChapterBadge(unread: 1, total: 1))
        #expect(series[0].listStatus == "Ch. 1 of 1 · 1 unread")
        #expect(series[0].progressFraction == 0)
        #expect(series[1].status == .completed)
        #expect(series[1].badge == ChapterBadge(unread: nil, total: 1))
        #expect(series[1].listStatus == "Finished · 1 chapter")
        #expect(series[2].status == .planToRead)
        #expect(series[2].listStatus == "1 chapter · not started")

        let grouped = LibraryCatalog.series(
            chapters: [
                chapter("a", "Ch 1", series: "Tide", finished: true, read: 1),
                chapter("b", "Ch 2", series: "Tide", read: 2),
                chapter("c", "Ch 10", series: "Tide"),
            ],
            saved: []
        )
        #expect(grouped.count == 1)
        #expect(grouped[0].chapterIDs == ["a", "b", "c"])
        #expect(grouped[0].unread == 2)
        #expect(grouped[0].read == 1)
        #expect(grouped[0].listStatus == "Ch. 1 of 3 · 2 unread")
        #expect(grouped[0].coverChapterID == "b")
        #expect(grouped[0].downloaded == 3)
        #expect(grouped[0].sourceDetail == "On this iPhone · 3 downloaded")
    }

    /// An extension series counts the chapters actually read, not every chapter up to the one read last. Its list line
    /// still says where the reader is.
    @Test func savedSeriesWithPerChapterReadsCountsOnlyThose() {
        func input(_ id: String, readChapters: Int?) -> LibrarySavedInput {
            LibrarySavedInput(
                id: id, title: id, addedAt: day, lastReadAt: day, categoryID: nil, source: .external,
                lastChapter: 877, chapterCount: 880, onHold: false, readChapters: readChapters
            )
        }
        let series = LibraryCatalog.series(chapters: [], saved: [input("a", readChapters: 1), input("b", readChapters: nil)])
        let perChapter = series.first { $0.title == "a" }
        let byPosition = series.first { $0.title == "b" }
        #expect(perChapter?.badge == ChapterBadge(unread: 879, total: 880))
        #expect(perChapter?.listStatus == "Ch. 877 of 880 · 879 unread")
        #expect(perChapter?.finishedChapters == 1)
        #expect(perChapter?.status == .reading)
        #expect(byPosition?.badge == ChapterBadge(unread: 3, total: 880))
        #expect(byPosition?.listStatus == "Ch. 877 of 880 · 3 unread")

        // Chapters marked read without opening any still start the series, and all of them read finishes it.
        let marked = LibrarySavedInput(
            id: "c", title: "c", addedAt: day, lastReadAt: nil, categoryID: nil, source: .external,
            lastChapter: 0, chapterCount: 4, onHold: false, readChapters: 4
        )
        let done = LibraryCatalog.series(chapters: [], saved: [marked])[0]
        #expect(done.status == .completed)
        #expect(done.badge == ChapterBadge(unread: nil, total: 4))
    }

    @Test func onHoldOverridesChapterStateAndFinishedSeriesDropsTheUnreadHalf() {
        let held = saved("h", "Static Bloom", .external, chapters: 120, reached: 106, read: 4, onHold: true)
        let done = saved("m", "Moth Lantern", .opds, chapters: 30, reached: 30, read: 9)
        let unknown = saved("q", "Quiet", .komga, chapters: 0, reached: 4, read: 1)
        let series = LibraryCatalog.series(chapters: [], saved: [held, done, unknown])
        #expect(series[0].status == .onHold)
        #expect(series[0].badge == ChapterBadge(unread: 14, total: 120))
        #expect(series[1].status == .completed)
        #expect(series[1].badge == ChapterBadge(unread: nil, total: 30))
        #expect(series[1].listStatus == "Finished · 30 chapters")
        #expect(series[2].badge == nil)
        #expect(series[2].status == .reading)
        #expect(series[2].listStatus == "In progress")
    }

    @Test func everyFilterAppliesToSavedAndLocalSeries() {
        let chapters = [
            chapter("local", "Paper Moon", series: "Paper Moon", category: "weekly"),
            chapter("done", "Red Ferry", finished: true, read: 2),
        ]
        let saved = [
            saved("k", "Ashen Tide", .komga, chapters: 48, reached: 46, read: 5, category: "weekly", also: ["잿빛"]),
            saved("v", "Iron Lotus", .kavita, chapters: 22),
            saved("o", "Moth", .opds, chapters: 30, reached: 30, read: 6),
            saved("x", "Hollow", .external, chapters: 12, reached: 4, read: 3, onHold: true),
        ]
        let all = LibraryCatalog.series(chapters: chapters, saved: saved)

        let unread = LibraryCatalog.filtered(all, category: .all, filters: LibraryFilters(unread: .include), query: "")
        #expect(unread.map(\.title) == ["Ashen Tide", "Iron Lotus", "Hollow", "Paper Moon"])

        let notDownloaded = LibraryCatalog.filtered(all, category: .all, filters: LibraryFilters(downloaded: .exclude), query: "")
        #expect(notDownloaded.map(\.title) == ["Ashen Tide", "Iron Lotus", "Moth", "Hollow"])

        let komga = LibraryCatalog.filtered(all, category: .all, filters: LibraryFilters(sources: [.komga, .kavita]), query: "")
        #expect(komga.map(\.title) == ["Ashen Tide", "Iron Lotus"])

        let weekly = LibraryCatalog.filtered(all, category: .category("weekly"), filters: .empty, query: "")
        #expect(weekly.map(\.title) == ["Ashen Tide", "Paper Moon"])

        let held = LibraryCatalog.filtered(all, category: .all, filters: LibraryFilters(statuses: [.onHold, .completed]), query: "")
        #expect(held.map(\.title) == ["Moth", "Hollow", "Red Ferry"])

        let notStarted = LibraryCatalog.filtered(all, category: .all, filters: LibraryFilters(started: .exclude), query: "")
        #expect(notStarted.map(\.title) == ["Iron Lotus", "Paper Moon"])

        let byAlt = LibraryCatalog.filtered(all, category: .all, filters: .empty, query: "잿")
        #expect(byAlt.map(\.title) == ["Ashen Tide"])

        let noUnread = LibraryCatalog.filtered(all, category: .all, filters: LibraryFilters(unread: .exclude), query: "")
        #expect(noUnread.map(\.title) == ["Moth", "Red Ferry"])
    }

    @Test func tabCountsFollowFiltersButNotTheSelectedCategory() {
        let chapters = [
            chapter("a", "A", category: "weekly"),
            chapter("b", "B"),
            chapter("c", "C", finished: true, read: 1),
        ]
        let saved = [saved("k", "K", .komga, chapters: 10, reached: 4, read: 2, category: "weekly")]
        let all = LibraryCatalog.series(chapters: chapters, saved: saved)
        let unread = LibraryFilters(unread: .include)
        let tabs = LibraryCatalog.tabs(
            series: all, categories: [("weekly", "Weekly"), ("seinen", "Seinen")], filters: unread, query: ""
        )
        #expect(tabs.map(\.title) == ["All", "Default", "Weekly", "Seinen"])
        #expect(tabs.map(\.count) == [3, 1, 2, 0])
        #expect(tabs[0].id == CategoryFilter.all.storageKey)
        #expect(tabs[1].filter == .uncategorized)
        let line = unread.summaryLine
        #expect(line == "1 filter · Unread")
        var several = LibraryFilters(unread: .include, statuses: [.reading], sources: [.komga, .external])
        #expect(several.activeCount == 4)
        #expect(several.summaryLine == "4 filters · Unread, Reading, Komga, External")
        several.unread = .exclude
        several.downloaded = .exclude
        several.started = .include
        #expect(several.summaryParts == ["No unread", "Not downloaded", "Started", "Reading", "Komga", "External"])
    }

    @Test func sortDirectionsAndReverseKeepAStableTieBreak() {
        let items = [
            LibrarySeries(origin: .comic("b"), title: "Volume 10", addedAt: day, source: .device, unread: 1, total: 3),
            LibrarySeries(origin: .comic("a"), title: "Volume 2", addedAt: day.addingTimeInterval(5), lastReadAt: day.addingTimeInterval(9), source: .komga, unread: 4, total: 8),
            LibrarySeries(origin: .comic("c"), title: "Alpha", addedAt: day.addingTimeInterval(5), source: .device, unread: 4, total: 1),
        ]
        let byTitle = LibraryCatalog.sorted(items, by: LibraryOrdering(sort: .title, reversed: false))
        #expect(byTitle.map(\.title) == ["Alpha", "Volume 2", "Volume 10"])
        let flipped = LibraryCatalog.sorted(items, by: LibraryOrdering(sort: .title, reversed: true))
        #expect(flipped.map(\.title) == ["Volume 10", "Volume 2", "Alpha"])
        let byUnread = LibraryCatalog.sorted(items, by: LibraryOrdering(sort: .unread, reversed: false))
        #expect(byUnread.map(\.id) == ["comic:a", "comic:c", "comic:b"])
        let byRead = LibraryCatalog.sorted(items, by: LibraryOrdering(sort: .lastRead, reversed: false))
        #expect(byRead.map(\.id) == ["comic:a", "comic:c", "comic:b"])
        let byTotal = LibraryCatalog.sorted(items, by: LibraryOrdering(sort: .total, reversed: true))
        #expect(byTotal.map(\.total) == [1, 3, 8])
    }

    @Test func migrationKeepsSortUnreadAndLayoutAndDropsFileTypeSources() {
        let zip = LibraryScreenState.migrated(from: LibraryLegacyPreferences(
            sortRaw: "lastRead", unreadOnly: true, sourceRaw: "zip", isGrid: false
        ))
        #expect(zip.ordering == LibraryOrdering(sort: .lastRead, reversed: false))
        #expect(zip.filters.unread == .include)
        #expect(zip.filters.sources.isEmpty)
        #expect(zip.display.grid == false)
        #expect(zip.display.showUnreadBadge == true)
        #expect(zip.filters.summaryLine == "1 filter · Unread")

        let komga = LibraryScreenState.migrated(from: LibraryLegacyPreferences(
            sortRaw: "title", unreadOnly: false, sourceRaw: "Komga", isGrid: true
        ))
        #expect(komga.filters.sources == [.komga])
        #expect(komga.ordering.sort == .title)

        let unknown = LibraryScreenState.migrated(from: LibraryLegacyPreferences(
            sortRaw: "nope", unreadOnly: false, sourceRaw: "", isGrid: true
        ))
        #expect(unknown == .standard)

        let encoded = zip.json()
        #expect(LibraryScreenState.decode(encoded) == zip)
        #expect(LibraryScreenState.decode("") == nil)
        #expect(LibraryScreenState.decode("nope") == nil)
        #expect(LibraryScreenState.decode("{}") == .standard)
        // A later field can be absent without throwing away filters the reader already saved.
        let partial = #"{"filters":{"unread":1},"ordering":{"sort":"title"}}"#
        let decoded = LibraryScreenState.decode(partial)
        #expect(decoded?.filters.unread == .include)
        #expect(decoded?.ordering.sort == .title)
        #expect(decoded?.display == .standard)
    }

    @Test func clearingFiltersLeavesSortAndDisplayAlone() {
        var state = LibraryScreenState(
            filters: LibraryFilters(unread: .include, sources: [.komga]),
            ordering: LibraryOrdering(sort: .unread, reversed: true),
            display: LibraryDisplay(grid: false, showSourceBadge: true)
        )
        #expect(state.filters.summaryLine == "2 filters · Unread, Komga")
        state.filters = .empty
        #expect(state.filters.summaryLine == nil)
        #expect(state.ordering.sort == .unread)
        #expect(state.ordering.reversed == true)
        #expect(state.display.grid == false)
        #expect(state.display.showSourceBadge == true)
    }

    @Test func triStateCyclesIncludeThenExclude() {
        #expect(TriFilter.any.cycled == .include)
        #expect(TriFilter.include.cycled == .exclude)
        #expect(TriFilter.exclude.cycled == .any)
        #expect(TriFilter.include.allows(true))
        #expect(!TriFilter.include.allows(false))
        #expect(TriFilter.exclude.allows(false))
        #expect(LibrarySourceKind(legacyToken: " images ") == nil)
        #expect(LibrarySourceKind(legacyToken: "kavita") == .kavita)
    }

    @Test func sameTitleFromTwoSourcesDoesNotClaimTheDownloads() {
        let file = chapter("1", "Ch 1", series: "Ashen Tide", finished: true, read: 1)
        let series = LibraryCatalog.series(
            chapters: [file],
            saved: [
                saved("first", "Ashen Tide", .komga, chapters: 10, reached: 1, read: 1),
                saved("second", "Ashen Tide", .opds, chapters: 10),
            ]
        )
        #expect(series.map(\.origin) == [.saved("first"), .saved("second"), .local("Ashen Tide")])
        #expect(series[0].downloaded == 0)
        #expect(series[1].downloaded == 0)
        #expect(series[2].chapterIDs == ["1"])
    }

    @Test func onHoldChapterMarksALocalSeriesAndMixedCategoriesStayUncategorized() {
        let series = LibraryCatalog.series(
            chapters: [
                chapter("a", "A", series: "Row", category: "one", onHold: true),
                chapter("b", "B", series: "Row", category: "two", finished: true, read: 2),
            ],
            saved: []
        )
        #expect(series[0].onHold)
        #expect(series[0].status == .onHold)
        #expect(series[0].categoryID == nil)
        #expect(series[0].addedAt == day)
    }
}
