import XCTest

@MainActor
final class ICloudSyncTests: ReaderUITestCase {
    /// Test builds aren't signed for iCloud, so the Labs switch is there but off and can't be turned on.
    func testLabsShowsICloudSyncOffWithoutTheEntitlement() {
        launch(.seeded)
        tab("More").tap()
        let labs = app.buttons["Labs"]
        XCTAssertTrue(labs.waitForExistence(timeout: 5))
        labs.tap()
        let toggle = app.switches["labs-icloud"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(toggle.isEnabled)
        XCTAssertEqual(toggle.label, "iCloud sync (Unavailable)")
        snap("70-labs-icloud-sync")
    }

    func testBackupAndRestoreNoLongerHasTheSwitch() {
        launch(.seeded)
        tab("More").tap()
        app.buttons["Backup & restore"].tap()
        XCTAssertTrue(app.buttons["Create backup"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.switches.matching(NSPredicate(format: "label BEGINSWITH 'iCloud sync'")).firstMatch.exists)
    }
}
