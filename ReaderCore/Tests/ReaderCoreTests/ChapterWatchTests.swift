import XCTest
@testable import ReaderCore

final class ChapterWatchTests: XCTestCase {
    private func chapter(_ id: String, series: String = "s1") -> WatchedChapter {
        WatchedChapter(id: id, series: series, seriesTitle: "Series", title: "Chapter \(id)")
    }

    func testFirstRunIsABaseline() {
        var watch = ChapterWatch()
        XCTAssertTrue(watch.update(with: [chapter("a"), chapter("b")]).isEmpty)
        XCTAssertTrue(watch.update(with: [chapter("a"), chapter("b")]).isEmpty)
    }

    func testNewChapterIsReportedOnce() {
        var watch = ChapterWatch()
        _ = watch.update(with: [chapter("a")])
        XCTAssertEqual(watch.update(with: [chapter("a"), chapter("b")]).map(\.id), ["b"])
        XCTAssertTrue(watch.update(with: [chapter("a"), chapter("b")]).isEmpty)
    }

    func testNewSeriesAndMissingSeriesDoNotAlert() {
        var watch = ChapterWatch()
        _ = watch.update(with: [chapter("a")])
        XCTAssertTrue(watch.update(with: [chapter("z", series: "s2")]).isEmpty) // s2 is a baseline; s1 not fetched
        XCTAssertEqual(watch.update(with: [chapter("a"), chapter("c")]).map(\.id), ["c"])
    }

    func testServerWideKeyAlertsForSeriesNotInBaseline() {
        var watch = ChapterWatch()
        let book = { (id: String, title: String) in
            WatchedChapter(id: id, series: "server/komga", seriesTitle: title, title: "Chapter \(id)")
        }
        _ = watch.update(with: [book("a", "One")])
        XCTAssertEqual(watch.update(with: [book("a", "One"), book("n", "Never seen")]).map(\.id), ["n"])
    }

    func testCapAndStillMarksAllSeen() {
        var watch = ChapterWatch()
        _ = watch.update(with: [chapter("0")])
        let burst = (1...8).map { chapter("\($0)") }
        XCTAssertEqual(watch.update(with: burst, limit: 3).count, 3)
        XCTAssertTrue(watch.update(with: burst, limit: 3).isEmpty)
    }

    func testCodableRoundTrip() throws {
        var watch = ChapterWatch()
        _ = watch.update(with: [chapter("a")])
        let decoded = try JSONDecoder().decode(ChapterWatch.self, from: JSONEncoder().encode(watch))
        XCTAssertEqual(decoded, watch)
    }
}
