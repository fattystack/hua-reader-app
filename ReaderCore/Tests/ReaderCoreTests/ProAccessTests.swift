import XCTest
@testable import ReaderCore

final class ProAccessTests: XCTestCase {
    func testFreeAllowsOneServer() {
        XCTAssertTrue(ProAccess.canAddServer(currentCount: 0, isPro: false))
        XCTAssertFalse(ProAccess.canAddServer(currentCount: 1, isPro: false))
    }

    func testProIsUnlimited() {
        XCTAssertTrue(ProAccess.canAddServer(currentCount: 50, isPro: true))
    }
}
