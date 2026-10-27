import XCTest
@testable import ReaderCore

final class SeriesMigrationTests: XCTestCase {
    func testSearchTermDropsTags() {
        XCTAssertEqual(SeriesMigration.searchTerm("Ashen Tide (Digital) [Scanlated]"), "Ashen Tide")
        XCTAssertEqual(SeriesMigration.searchTerm("(Only Tag)"), "(Only Tag)")
    }

    func testChapterNumber() {
        XCTAssertEqual(SeriesMigration.chapterNumber("Vol. 2 Ch. 15.5"), 15.5)
        XCTAssertEqual(SeriesMigration.chapterNumber("Fixture Volume 1 (2019)"), 1)
        XCTAssertNil(SeriesMigration.chapterNumber("Prologue"))
    }

    func testMatchPairsByNumberOnce() {
        let result = SeriesMigration.match(
            local: ["Vol 1 (Scan)", "Vol 2", "Vol 2 again", "Extra", "Vol 9"],
            target: ["Volume 2", "Volume 1", "Volume 3"]
        )
        XCTAssertEqual(result, [1, 0, nil, nil, nil])
    }
}
