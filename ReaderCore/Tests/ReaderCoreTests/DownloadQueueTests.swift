import XCTest
@testable import ReaderCore

final class DownloadQueueTests: XCTestCase {
    private func item(_ id: String) -> DownloadItem {
        DownloadItem(id: id, title: id, series: "S", fileExtension: "cbz")
    }

    func testChapterStatus() {
        var running = item("a")
        XCTAssertEqual(DownloadQueueState.status(of: nil, stem: "a", library: []), .notDownloaded)
        XCTAssertEqual(DownloadQueueState.status(of: running, stem: "a", library: []), .inProgress)
        running.state = .downloading
        XCTAssertEqual(DownloadQueueState.status(of: running, stem: "a", library: []), .inProgress)
        running.state = .failed("x")
        XCTAssertEqual(DownloadQueueState.status(of: running, stem: "a", library: []), .notDownloaded)
        running.state = .done
        XCTAssertEqual(DownloadQueueState.status(of: running, stem: "a", library: []), .downloaded)
        XCTAssertEqual(DownloadQueueState.status(of: nil, stem: "a", library: ["a"]), .downloaded)
    }

    func testRunsOneAtATimeInOrder() {
        var queue = DownloadQueueState()
        queue.add([item("a"), item("b")])
        XCTAssertEqual(queue.startNext()?.id, "a")
        XCTAssertNil(queue.startNext())
        queue.finish("a")
        XCTAssertEqual(queue.startNext()?.id, "b")
    }

    func testAddSkipsKnownItemsAndRequeuesFailed() {
        var queue = DownloadQueueState()
        queue.add([item("a"), item("b")])
        _ = queue.startNext()
        queue.finish("a")
        _ = queue.startNext()
        queue.fail("b", "boom")
        queue.add([item("a"), item("b"), item("c")])
        XCTAssertEqual(queue.items.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(queue.items[0].state, .done)
        XCTAssertEqual(queue.items[1].state, .waiting)
    }

    func testProgressOnlyForRunningItem() {
        var queue = DownloadQueueState()
        queue.add([item("a"), item("b")])
        queue.progress("a", done: 1, total: 4)
        XCTAssertNil(queue.items[0].progress)
        _ = queue.startNext()
        queue.progress("a", done: 3, total: 4)
        XCTAssertEqual(queue.items[0].progress, .init(done: 3, total: 4))
        XCTAssertEqual(queue.items[0].progress?.fraction, 0.75)
        queue.progress("a", done: 9, total: 4)
        XCTAssertEqual(queue.items[0].progress?.done, 4)
        queue.progress("b", done: 1, total: 2)
        XCTAssertNil(queue.items[1].progress)
        queue.pause()
        XCTAssertNil(queue.items[0].progress)
        queue.progress("a", done: 2, total: 4)
        XCTAssertNil(queue.items[0].progress)
    }

    func testPauseReturnsRunningItemAndResumeContinues() {
        var queue = DownloadQueueState()
        queue.add([item("a")])
        _ = queue.startNext()
        queue.pause()
        XCTAssertEqual(queue.items[0].state, .waiting)
        XCTAssertNil(queue.startNext())
        queue.resume()
        XCTAssertEqual(queue.startNext()?.id, "a")
    }

    func testRetryOnlyTouchesFailed() {
        var queue = DownloadQueueState()
        queue.add([item("a"), item("b")])
        _ = queue.startNext()
        queue.fail("a", "x")
        queue.retry("a")
        queue.retry("b")
        XCTAssertEqual(queue.items.map(\.state), [.waiting, .waiting])
        XCTAssertTrue(queue.hasWork)
    }

    func testRangeAndMissing() {
        XCTAssertEqual(DownloadQueueState.range(from: 2, to: 4, count: 10), [1, 2, 3])
        XCTAssertEqual(DownloadQueueState.range(from: 4, to: 2, count: 10), [1, 2, 3])
        XCTAssertEqual(DownloadQueueState.range(from: 0, to: 99, count: 3), [0, 1, 2])
        XCTAssertEqual(DownloadQueueState.range(from: 5, to: 6, count: 3), [])
        XCTAssertEqual(DownloadQueueState.missing(["a", "b", "c"], inLibrary: ["b"]), [0, 2])
    }

    func testFileStemReplacesPathCharacters() {
        XCTAssertEqual(DownloadItem(id: "x", title: "A/B: C", series: "", fileExtension: "cbz").fileStem, "A-B- C")
        XCTAssertEqual(DownloadItem(id: "x", title: "", series: "", fileExtension: "cbz").fileStem, "Download")
        XCTAssertEqual(DownloadItem.stem(of: ".."), "Download", "would resolve to the parent folder")
        XCTAssertEqual(DownloadItem.stem(of: "."), "Download")
        XCTAssertEqual(DownloadItem.stem(of: " ../x"), "-x", "separators and leading dots stripped")
        XCTAssertEqual(DownloadItem.stem(of: ".hidden"), "hidden")
    }
}

final class FollowPagesTests: XCTestCase {
    func testSelfLinkingFeedStops() async {
        let url = URL(string: "https://x/a")!
        var calls = 0
        let result = await followPages(from: url) { _ in calls += 1; return ([1], url) }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(result.items, [1])
        XCTAssertNil(result.error)
    }

    func testCyclesAndPageCap() async {
        let a = URL(string: "https://x/a")!, b = URL(string: "https://x/b")!
        let cycle = await followPages(from: a) { u in ([1], u == a ? b : a) }
        XCTAssertEqual(cycle.items.count, 2)
        var n = 0
        let endless = await followPages(from: a, maxPages: 5) { _ in n += 1; return ([n], URL(string: "https://x/\(n)")!) }
        XCTAssertEqual(endless.items.count, 5)
    }
}

final class RangeWithLibraryTests: XCTestCase {
    func testRangeCountsEntriesAlreadyInLibrary() {
        let titles = (1...15).map { "Ch \($0)" }
        let library = Set(titles[0..<5])
        // Feed #6-#10 stays #6-#10 even though #1-#5 are downloaded.
        XCTAssertEqual(DownloadQueueState.range(from: 6, to: 10, titles: titles, inLibrary: library), Array(5..<10))
        // A range that overlaps the library only keeps what is missing.
        XCTAssertEqual(DownloadQueueState.range(from: 4, to: 7, titles: titles, inLibrary: library), [5, 6])
        XCTAssertEqual(DownloadQueueState.range(from: 1, to: 5, titles: titles, inLibrary: library), [])
    }
}
