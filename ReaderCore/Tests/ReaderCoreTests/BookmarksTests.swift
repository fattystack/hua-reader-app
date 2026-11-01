import Foundation
import Testing
@testable import ReaderCore

@Suite struct BookmarksTests {
    @Test func toggleAddsSortedAndRemoves() {
        #expect(Bookmarks.toggled([5], page: 2) == [2, 5])
        #expect(Bookmarks.toggled([2, 5], page: 2) == [5])
    }

    @Test func pendingTapsBuildOnEachOtherAndShowBeforeTheyAreWritten() {
        let chapter = UUID()
        var pending = PendingBookmarks.toggled(nil, chapterID: chapter, saved: [5], page: 2)
        #expect(pending.pages == [2, 5])
        pending = PendingBookmarks.toggled(pending, chapterID: chapter, saved: [5], page: 7)
        #expect(pending.pages == [2, 5, 7])
        pending = PendingBookmarks.toggled(pending, chapterID: chapter, saved: [5], page: 5)
        #expect(PendingBookmarks.shown(pending, chapterID: chapter, saved: [5]) == [2, 7])
        #expect(pending.write(over: [5]) == [2, 7])
    }

    @Test func pendingTapsBelongToTheirChapter() {
        let first = UUID()
        let second = UUID()
        let pending = PendingBookmarks.toggled(nil, chapterID: first, saved: [], page: 3)
        // Another chapter shows its own saved list, and a tap there starts from it.
        #expect(PendingBookmarks.shown(pending, chapterID: second, saved: [1]) == [1])
        #expect(PendingBookmarks.toggled(pending, chapterID: second, saved: [1], page: 4) == PendingBookmarks(chapterID: second, pages: [1, 4]))
        #expect(pending.chapterID == first)
        #expect(PendingBookmarks.shown(nil, chapterID: first, saved: [8]) == [8])
    }

    @Test func tapsThatCancelOutWriteNothing() {
        let chapter = UUID()
        let on = PendingBookmarks.toggled(nil, chapterID: chapter, saved: [1], page: 6)
        let off = PendingBookmarks.toggled(on, chapterID: chapter, saved: [1], page: 6)
        #expect(off.pages == [1])
        #expect(off.write(over: [1]) == nil)
    }

    @Test func parse() {
        #expect(ChapterSubtitle.parse("Ashen Tide Vol. 3") == "Vol. 3")
        #expect(ChapterSubtitle.parse("Ashen Tide - Chapter 12.5") == "Ch. 12.5")
        #expect(ChapterSubtitle.parse("vol3 ch12") == "Vol. 3 · Ch. 12")
        #expect(ChapterSubtitle.parse("Sample Manga") == nil)
        #expect(ChapterSubtitle.parse("Archive 2") == nil)
    }

    @Test func makePrefersSeries() {
        let a = ChapterSubtitle.make(title: "Ch. 12 The Lighthouse", seriesName: "Ashen Tide")
        #expect(a.title == "Ashen Tide")
        #expect(a.subtitle == "Ch. 12 The Lighthouse")
        let b = ChapterSubtitle.make(title: "Ashen Tide Vol. 3", seriesName: nil)
        #expect(b.title == "Ashen Tide Vol. 3")
        #expect(b.subtitle == "Vol. 3")
    }
}
