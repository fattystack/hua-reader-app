import XCTest

@MainActor
final class ICloudSyncTests: ReaderUITestCase {
    /// UI test launches keep iCloud sync off even in a build signed for iCloud (`CloudSync.isAvailable`), so seeding
    /// can't delete a synced library. The switch on Backup & restore is there but off and can't be turned on.
    func testBackupAndRestoreShowsICloudSyncUnavailable() {
        launch(.seeded)
        tab("More").tap()
        app.buttons["Backup & restore"].tap()
        XCTAssertTrue(app.navigationBars["Backup & restore"].waitForExistence(timeout: 5))
        let toggle = app.switches["icloud-sync"]
        for _ in 0..<4 where !toggle.isHittable { app.swipeUp() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(toggle.isEnabled)
        XCTAssertEqual(toggle.label, "iCloud sync (Unavailable)")
        snap("70-backup-icloud-sync")
    }

    func testMoreHasNoLabsRow() {
        launch(.seeded)
        tab("More").tap()
        XCTAssertTrue(app.buttons["Backup & restore"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Labs"].exists)
    }
}
