import Foundation
import Testing
@testable import ReaderCore

@Suite struct ChapterNavigationTests {
    private func chapters(_ pairs: [(String, String)]) -> [ReaderChapter] {
        pairs.map { ReaderChapter(id: $0.0, title: $0.1) }
    }

    @Test func nextAndPreviousFollowReadingOrder() {
        let list = chapters([("c10", "Chapter 10"), ("c2", "Ch. 2"), ("c1", "Ch. 1 · Dawn")])
        let neighbors = ChapterNavigation.neighbors(of: "c2", in: list)
        #expect(neighbors.previous?.id == "c1")
        #expect(neighbors.next?.id == "c10")
        #expect(ChapterNavigation.neighbors(of: "c1", in: list).previous == nil)
        #expect(ChapterNavigation.neighbors(of: "c10", in: list).next == nil)
    }

    @Test func missingIdAndEmptyListHaveNoNeighbor() {
        let list = chapters([("a", "Ch. 1"), ("b", "Ch. 2")])
        #expect(ChapterNavigation.next(of: "missing", in: list) == nil)
        #expect(ChapterNavigation.previous(of: "missing", in: list) == nil)
        #expect(ChapterNavigation.next(of: "a", in: []) == nil)
        #expect(ChapterNavigation.previous(of: "a", in: []) == nil)
    }

    @Test func singleChapterHasNoNeighbor() {
        let list = chapters([("only", "Ch. 4")])
        #expect(ChapterNavigation.neighbors(of: "only", in: list).previous == nil)
        #expect(ChapterNavigation.neighbors(of: "only", in: list).next == nil)
    }

    @Test func duplicateIdUsesTheFirstMatch() {
        let list = chapters([("a", "Ch. 1"), ("a", "Ch. 2"), ("b", "Ch. 3")])
        let ordered = ChapterNavigation.readingOrder(list)
        #expect(ChapterNavigation.next(of: "a", in: ordered)?.title == "Ch. 2")
        #expect(ChapterNavigation.previous(of: "b", in: ordered)?.id == "a")
    }

    @Test func volumesSortBeforeChaptersWhenEveryTitleHasANumber() {
        let list = chapters([
            ("v2", "Volume 2"),
            ("c2", "Chapter 2"),
            ("v10", "Vol. 10"),
            ("v1", "Vol. 1"),
        ])
        #expect(ChapterNavigation.readingOrder(list).map(\.id) == ["v1", "v2", "v10", "c2"])
    }

    @Test func unnumberedChaptersStayWhereTheCallerPutThem() {
        let list = chapters([("p", "Prologue"), ("c1", "Chapter 1"), ("c2", "Chapter 2")])
        #expect(ChapterNavigation.readingOrder(list).map(\.id) == ["p", "c1", "c2"])
        #expect(ChapterNavigation.neighbors(of: "c2", in: list).next == nil)
        #expect(ChapterNavigation.neighbors(of: "c1", in: list).previous?.id == "p")
    }

    @Test func newestFirstWithoutNumbersReadsOldestFirstAfterReversing() {
        let stored = chapters([("two", "Part Two"), ("one", "Part One")])
        let oldest = SeriesChapterOrder.readingOrder(stored, storedNewestFirst: true)
        #expect(ChapterNavigation.readingOrder(oldest).map(\.id) == ["one", "two"])
        let neighbors = ChapterNavigation.neighbors(of: "one", in: oldest)
        #expect(neighbors.previous == nil)
        #expect(neighbors.next?.id == "two")
    }

    @Test func listWithoutNumbersKeepsCallerOrder() {
        let list = chapters([("b", "Riptide"), ("a", "The Lighthouse")])
        #expect(ChapterNavigation.readingOrder(list).map(\.id) == ["b", "a"])
        #expect(ChapterNavigation.next(of: "b", in: list)?.id == "a")
    }

    @Test func halfStepsStayInOrder() {
        let list = chapters([("a", "Ch. 12.5"), ("b", "Ch. 12"), ("c", "Ch. 13")])
        #expect(ChapterNavigation.readingOrder(list).map(\.id) == ["b", "a", "c"])
    }

    @Test func displayTitleNormalizesChapterNames() {
        #expect(ChapterNavigation.displayTitle("Chapter 12 - The Lighthouse") == "Ch. 12 · The Lighthouse")
        #expect(ChapterNavigation.displayTitle("Ch. 12 · The Lighthouse") == "Ch. 12 · The Lighthouse")
        #expect(ChapterNavigation.displayTitle("Ch 13: Riptide") == "Ch. 13 · Riptide")
        #expect(ChapterNavigation.displayTitle("Chapter 7") == "Ch. 7")
        #expect(ChapterNavigation.displayTitle("The Lighthouse") == "The Lighthouse")
        #expect(ChapterNavigation.displayTitle("  Ch. 12.5 · Extra  ") == "Ch. 12.5 · Extra")
    }

    @Test func chapterNameIsTheTextAfterTheNumber() {
        #expect(ChapterNavigation.chapterName("Ch 13: Riptide") == "Riptide")
        #expect(ChapterNavigation.chapterName("Chapter 12 - The Lighthouse") == "The Lighthouse")
        #expect(ChapterNavigation.chapterName("Chapter 7") == nil)
        #expect(ChapterNavigation.chapterName("The Lighthouse") == nil)
    }

    @Test func barAndPullLabels() {
        #expect(ChapterNavigation.barLabel("Chapter 12 - The Lighthouse") == "Ch. 12")
        #expect(ChapterNavigation.barLabel("Fixture Volume 2") == "Vol. 2")
        #expect(ChapterNavigation.barLabel("Riptide") == "Riptide")
        #expect(ChapterNavigation.pullLabel("Ch. 13 · Riptide") == "Ch 13")
        #expect(ChapterNavigation.pullLabel("Volume 2") == "Vol. 2")
    }
}

@Suite struct ChapterPullTests {
    @Test func zeroTravelDoesNotFill() {
        #expect(ChapterPull.dampedOffset(fingerTravel: 0) == 0)
        #expect(ChapterPull.progress(overscroll: 0, viewport: 800) == 0)
        #expect(!ChapterPull.isArmed(overscroll: 0, viewport: 800))
    }

    @Test func dampedOffsetHitsThresholdAtTheSpecTravel() {
        // (1 − 1/(x·0.55/120 + 1))·120 = 80  ⇒  x = 2·120/0.55
        let travel = 2 * ChapterPull.resistance / 0.55
        let at = ChapterPull.dampedOffset(fingerTravel: travel)
        #expect(abs(at - ChapterPull.threshold) < 0.02)
        #expect(ChapterPull.dampedOffset(fingerTravel: travel - 1) < ChapterPull.threshold)
        #expect(ChapterPull.dampedOffset(fingerTravel: travel + 20) > ChapterPull.threshold)
    }

    @Test func fingerTravelRoundTripsTheNativeRubberBand() {
        let viewport: CGFloat = 844
        let overscroll: CGFloat = 140
        let travel = ChapterPull.fingerTravel(overscroll: overscroll, viewport: viewport)
        let rebuilt = (1 - 1 / (travel * 0.55 / viewport + 1)) * viewport
        #expect(abs(rebuilt - overscroll) < 0.5)
    }

    @Test func arrowHoldLatchesUntilThePullIsGone() {
        #expect(ChapterPull.isHeld(false, armed: true, overscroll: 200))
        // Eased back under the threshold with the finger still down: still held.
        #expect(ChapterPull.isHeld(true, armed: false, overscroll: 40))
        // Back at the edge: released.
        #expect(!ChapterPull.isHeld(true, armed: false, overscroll: 0))
        // Never armed: never held.
        #expect(!ChapterPull.isHeld(false, armed: false, overscroll: 40))
    }

    @Test func progressIsClamped() {
        #expect(ChapterPull.progress(overscroll: -20, viewport: 800) == 0)
        #expect(ChapterPull.progress(overscroll: 10_000, viewport: 800) == 1)
    }
}
