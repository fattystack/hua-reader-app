import Foundation
import Testing
@testable import ReaderCore

@Suite struct NewChaptersTests {
    @Test func countsChaptersPastTheBaselineThatAreStillUnread() {
        #expect(NewChapters.count(chapterCount: 12, baseline: 10, unread: 5) == 2)
        // Caught up: no badge, whatever is unread.
        #expect(NewChapters.count(chapterCount: 12, baseline: nil, unread: 5) == 0)
        // The new chapters were marked read elsewhere: only what is unread counts.
        #expect(NewChapters.count(chapterCount: 12, baseline: 10, unread: 1) == 1)
        #expect(NewChapters.count(chapterCount: 12, baseline: 10, unread: 0) == 0)
        // The source dropped chapters after the baseline was set.
        #expect(NewChapters.count(chapterCount: 8, baseline: 10, unread: 3) == 0)
    }

    @Test func aRefreshThatAddsChaptersToACaughtUpSeriesKeepsTheCountFromBefore() {
        #expect(NewChapters.baseline(nil, refreshedFrom: 10, to: 12) == 10)
    }

    @Test func aSecondRefreshBeforeOpeningAddsUp() {
        let first = NewChapters.baseline(nil, refreshedFrom: 10, to: 12)
        let second = NewChapters.baseline(first, refreshedFrom: 12, to: 15)
        #expect(second == 10)
        #expect(NewChapters.count(chapterCount: 15, baseline: second, unread: 5) == 5)
    }

    @Test func theFirstCountAndAShorterListAreNotNew() {
        // 0 is an unknown count: a series' first answer must not turn every chapter gold.
        #expect(NewChapters.baseline(nil, refreshedFrom: 0, to: 40) == nil)
        #expect(NewChapters.baseline(nil, refreshedFrom: 40, to: 38) == nil)
        #expect(NewChapters.baseline(nil, refreshedFrom: 40, to: 40) == nil)
    }

    @Test func theLibraryCardCarriesTheCount() {
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        func saved(_ id: String, baseline: Int?) -> LibrarySavedInput {
            LibrarySavedInput(
                id: id, title: id, addedAt: day, lastReadAt: day, categoryID: nil, source: .external,
                lastChapter: 10, chapterCount: 12, onHold: false, newChaptersBaseline: baseline
            )
        }
        let series = LibraryCatalog.series(chapters: [], saved: [saved("new", baseline: 10), saved("seen", baseline: nil)])
        let byID = Dictionary(uniqueKeysWithValues: series.map { ($0.id, $0) })
        #expect(byID["saved:new"]?.newChapters == 2)
        #expect(byID["saved:new"]?.unread == 2)
        #expect(byID["saved:seen"]?.newChapters == 0)
        #expect(byID["saved:seen"]?.unread == 2)
    }
}
