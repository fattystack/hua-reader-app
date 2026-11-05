import Testing
@testable import ReaderCore

@Suite struct PageFetchOrderTests {
    /// Every pick in turn, as the reader would see them with nothing cached and the reader standing still.
    private static func order(reader: Int, count: Int, done: Set<Int> = []) -> [Int] {
        var taken = done
        var picks: [Int] = []
        while let next = PageFetchOrder.next(reader: reader, count: count, isDone: { taken.contains($0) }) {
            picks.append(next)
            taken.insert(next)
        }
        return picks
    }

    @Test func startsOnTheReadersPageAndGoesInReadingOrder() {
        #expect(Self.order(reader: 5, count: 10) == [5, 6, 7, 8, 9, 4, 3, 2, 1, 0])
    }

    @Test func aSwipeBackFetchesThatPageNext() {
        // Opened on page 5, pages 5 to 7 are in, and the reader swipes back to page 4.
        let done: Set<Int> = [5, 6, 7]
        #expect(PageFetchOrder.next(reader: 4, count: 10, isDone: { done.contains($0) }) == 4)
        #expect(PageFetchOrder.next(reader: 4, count: 10, isDone: { done.contains($0) || $0 == 4 }) == 8)
    }

    @Test func fromTheFirstPageItIsPlainOrder() {
        #expect(Self.order(reader: 0, count: 5) == [0, 1, 2, 3, 4])
    }

    @Test func fromTheLastPageItWalksBack() {
        #expect(Self.order(reader: 4, count: 5) == [4, 3, 2, 1, 0])
    }

    @Test func skipsPagesAlreadyDoneOrRunning() {
        #expect(Self.order(reader: 2, count: 6, done: [2, 3]) == [4, 5, 1, 0])
    }

    @Test func aJumpAheadIsFetchedNext() {
        // The reader opened on page 0, three pages are in, and a swipe lands on page 15.
        let done: Set<Int> = [0, 1, 2]
        #expect(PageFetchOrder.next(reader: 15, count: 23, isDone: { done.contains($0) }) == 15)
        #expect(PageFetchOrder.next(reader: 15, count: 23, isDone: { done.contains($0) || $0 == 15 }) == 16)
    }

    @Test func nothingLeftOrNoPages() {
        #expect(PageFetchOrder.next(reader: 0, count: 3, isDone: { _ in true }) == nil)
        #expect(PageFetchOrder.next(reader: 0, count: 0, isDone: { _ in false }) == nil)
    }

    @Test func aReaderOutsideTheChapterIsClamped() {
        #expect(PageFetchOrder.next(reader: 40, count: 3, isDone: { _ in false }) == 2)
        #expect(PageFetchOrder.next(reader: -1, count: 3, isDone: { _ in false }) == 0)
    }

    @Test func aPageWaitsForTheOnesBeforeIt() {
        // Pages 0 to 3 are downloading and page 2 finishes first.
        #expect(!PageFetchOrder.mayShow(2, reader: 0, inFlight: [0, 1, 3]))
        // Page 0 is in; page 1 still holds page 2 back.
        #expect(PageFetchOrder.mayShow(0, reader: 0, inFlight: [1, 3]))
        #expect(!PageFetchOrder.mayShow(2, reader: 0, inFlight: [1, 3]))
        // Page 1 is in, so page 2 follows it. Page 3, still downloading, is after page 2 and doesn't hold it.
        #expect(PageFetchOrder.mayShow(2, reader: 0, inFlight: [3]))
    }

    @Test func thePageOnScreenComesFirst() {
        #expect(!PageFetchOrder.mayShow(6, reader: 5, inFlight: [5]))
        #expect(PageFetchOrder.mayShow(5, reader: 5, inFlight: [6, 7]))
    }

    @Test func pagesBehindTheReaderFillInTowardsTheStart() {
        #expect(!PageFetchOrder.mayShow(2, reader: 5, inFlight: [3]))
        #expect(PageFetchOrder.mayShow(3, reader: 5, inFlight: [2, 1]))
        // A page ahead doesn't hold back a page behind, nor the other way round.
        #expect(PageFetchOrder.mayShow(3, reader: 5, inFlight: [8]))
        #expect(PageFetchOrder.mayShow(8, reader: 5, inFlight: [3]))
    }

    @Test func aJumpAheadShowsAtOnce() {
        // Pages 3 to 5 are downloading when a swipe lands on page 15, and page 15 is in first.
        #expect(PageFetchOrder.mayShow(15, reader: 15, inFlight: [3, 4, 5]))
    }
}
