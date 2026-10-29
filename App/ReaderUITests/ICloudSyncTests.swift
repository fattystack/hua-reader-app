import XCTest

@MainActor
final class ICloudSyncTests: ReaderUITestCase {
    func testSettingsHidesICloudSyncUntilAvailable() {
        launch(.seeded)
        tab("More").tap()
        app.buttons["Backup and restore"].tap()
        XCTAssertTrue(app.buttons["Create backup"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.switches["iCloud Sync (Pro)"].exists)
        XCTAssertFalse(app.staticTexts["Available in a future update."].exists)
        app.swipeUp()
        snap("30-settings-icloud-sync")
    }
}
