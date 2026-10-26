import Testing
@testable import ReaderCore

@Suite struct BookmarksTests {
    @Test func toggleAddsSortedAndRemoves() {
        #expect(Bookmarks.toggled([5], page: 2) == [2, 5])
        #expect(Bookmarks.toggled([2, 5], page: 2) == [5])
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
