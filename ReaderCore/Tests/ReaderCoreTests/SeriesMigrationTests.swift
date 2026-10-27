import XCTest
@testable import ReaderCore

final class SeriesMigrationTests: XCTestCase {
    func testSearchTermDropsTags() {
        XCTAssertEqual(SeriesMigration.searchTerm("Ashen Tide (Digital) [Scanlated]"), "Ashen Tide")
        XCTAssertEqual(SeriesMigration.searchTerm("(Only Tag)"), "(Only Tag)")
    }

    func testChapterKey() {
        XCTAssertEqual(SeriesMigration.chapterKey("Vol. 2 Ch. 15.5")?.number, 15.5)
        XCTAssertEqual(SeriesMigration.chapterKey("Ch. 5 Part 2")?.number, 5)
        XCTAssertEqual(SeriesMigration.chapterKey("Fixture Volume 1 (2019)")?.unit, .volume)
        XCTAssertEqual(SeriesMigration.chapterKey("Fixture Volume 1 (2019)")?.number, 1)
        XCTAssertEqual(SeriesMigration.chapterKey("Ashen #12")?.number, 12)
        XCTAssertEqual(SeriesMigration.chapterKey("Ashen Tide v01")?.unit, .volume)
        XCTAssertEqual(SeriesMigration.chapterKey("012")?.unit, .chapter)
        XCTAssertNil(SeriesMigration.chapterKey("Prologue"))
    }

    func testMatchNeverPairsVolumesWithChapters() {
        let result = SeriesMigration.match(local: ["Ch. 1", "Ch. 2", "Ch. 5 Part 2", "Vol. 3"], target: ["Vol. 1", "Vol. 2", "Chapter 2", "Volume 3"])
        XCTAssertEqual(result, [nil, 2, nil, 3])
    }

    func testMatchPairsByNumberOnce() {
        let result = SeriesMigration.match(
            local: ["Vol 1 (Scan)", "Vol 2", "Vol 2 again", "Extra", "Vol 9"],
            target: ["Volume 2", "Volume 1", "Volume 3"]
        )
        XCTAssertEqual(result, [1, 0, nil, nil, nil])
    }

    func testMatchesStemmedTargetTitles() {
        // MigrateView matches against download stems ("Vol. 1: Arrival" is saved as "Vol. 1- Arrival").
        let target = ["Vol. 1: Arrival", "Vol. 2/Return"].map(DownloadItem.stem(of:))
        XCTAssertEqual(target, ["Vol. 1- Arrival", "Vol. 2-Return"])
        XCTAssertEqual(SeriesMigration.match(local: ["Ashen Tide v02", "Ashen Tide Vol 1"], target: target), [1, 0])
    }

    func testRetitleCountsAlreadyMatchingTitles() {
        // Same-name target: titles already line up, so they count and are not renamed.
        let same = SeriesMigration.retitle(local: ["Vol. 1", "Vol. 2"], target: ["Vol. 1", "Vol. 2"], existing: [])
        XCTAssertEqual(same.titles, ["Vol. 1", "Vol. 2"])
        XCTAssertEqual(same.matched, 2)
    }

    func testRetitleKeepsDuplicateGuard() {
        let result = SeriesMigration.retitle(local: ["Ashen v1", "Ashen v2", "Extra"], target: ["Vol. 1", "Vol. 2"], existing: ["Vol. 1"])
        XCTAssertEqual(result.titles, ["Ashen v1", "Vol. 2", "Extra"])
        XCTAssertEqual(result.matched, 1)
    }
}
