import XCTest
import ReaderCore

final class ReaderCoreLinkageTests: XCTestCase {
    func testPackageIsLinkedIntoTheApp() {
        XCTAssertEqual(ReadingMode.suggested(for: []), .rtl)
        XCTAssertEqual(Credits.dependencies.map(\.name), ["ZIPFoundation"])
        XCTAssertEqual(PageList.kind(forFileName: "story.cbz"), .archive)
    }
}
