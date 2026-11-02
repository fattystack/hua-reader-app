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

    @Test func startsOnTheReadersPageAndLooksAheadFirst() {
        #expect(Self.order(reader: 5, count: 10) == [5, 6, 7, 4, 8, 9, 3, 2, 1, 0])
    }

    @Test func fromTheFirstPageItIsPlainOrder() {
        #expect(Self.order(reader: 0, count: 5) == [0, 1, 2, 3, 4])
    }

    @Test func fromTheLastPageItWalksBack() {
        #expect(Self.order(reader: 4, count: 5) == [4, 3, 2, 1, 0])
    }

    @Test func skipsPagesAlreadyDoneOrRunning() {
        #expect(Self.order(reader: 2, count: 6, done: [2, 3]) == [4, 1, 5, 0])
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
}
