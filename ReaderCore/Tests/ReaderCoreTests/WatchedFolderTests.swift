import XCTest
@testable import ReaderCore

final class WatchedFolderTests: XCTestCase {
    func testNewFilesSkipsSeenUnsupportedAndHidden() {
        let date = Date(timeIntervalSince1970: 1_000)
        let a = WatchedFile(name: "b.cbz", size: 10, modified: date)
        let old = WatchedFile(name: "a.pdf", size: 5, modified: date)
        let files = [
            a, old,
            WatchedFile(name: "page.jpg", size: 1, modified: date),
            WatchedFile(name: "notes.txt", size: 1, modified: date),
            WatchedFile(name: ".hidden.cbz", size: 1, modified: date),
        ]
        XCTAssertEqual(WatchedFolder.newFiles(files, seen: [old.key]), [a])
        XCTAssertEqual(WatchedFolder.newFiles(files, seen: []).map(\.name), ["a.pdf", "b.cbz"])
        // A replaced file (new size) is new again.
        let changed = WatchedFile(name: "a.pdf", size: 6, modified: date)
        XCTAssertEqual(WatchedFolder.newFiles([changed], seen: [old.key]), [changed])
    }
}
