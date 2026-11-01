import Foundation
import Testing
@testable import ReaderCore

@Suite struct BookmarksTests {
    @Test func toggleAddsSortedAndRemoves() {
        #expect(Bookmarks.toggled([5], page: 2) == [2, 5])
        #expect(Bookmarks.toggled([2, 5], page: 2) == [5])
    }

    @Test func heldTapsBuildOnEachOtherAndShowBeforeTheyAreWritten() {
        let chapter = UUID()
        var hold = HeldBookmarks()
        #expect(hold.shown(chapterID: chapter, saved: [5]) == [5])
        hold.toggle(page: 2, chapterID: chapter, saved: [5])
        hold.toggle(page: 7, chapterID: chapter, saved: [5])
        hold.toggle(page: 5, chapterID: chapter, saved: [5])
        #expect(hold.shown(chapterID: chapter, saved: [5]) == [2, 7])
        let written = hold.take(saved: { _ in [5] })
        #expect(written == [chapter: [2, 7]])
        #expect(hold.isEmpty)
        #expect(hold.shown(chapterID: chapter, saved: [2, 7]) == [2, 7])
    }

    @Test func eachChapterKeepsItsOwnTaps() {
        let first = UUID()
        let second = UUID()
        var hold = HeldBookmarks()
        hold.toggle(page: 3, chapterID: first, saved: [])
        // Another chapter shows its own saved list, and a tap there starts from it.
        #expect(hold.shown(chapterID: second, saved: [1]) == [1])
        hold.toggle(page: 4, chapterID: second, saved: [1])
        let saved: [UUID: [Int]] = [first: [], second: [1]]
        let written = hold.take(saved: { saved[$0] })
        #expect(written == [first: [3], second: [1, 4]])
    }

    @Test func tapsThatCancelOutOrLostTheirChapterWriteNothing() {
        let kept = UUID()
        let gone = UUID()
        var hold = HeldBookmarks()
        hold.toggle(page: 6, chapterID: kept, saved: [1])
        hold.toggle(page: 6, chapterID: kept, saved: [1])
        hold.toggle(page: 2, chapterID: gone, saved: [])
        #expect(!hold.isEmpty)
        let written = hold.take(saved: { $0 == kept ? [1] : nil })
        #expect(written.isEmpty)
        #expect(hold.isEmpty)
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
