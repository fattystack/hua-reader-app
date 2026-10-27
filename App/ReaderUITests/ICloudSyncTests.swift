import XCTest

@MainActor
final class ICloudSyncTests: ReaderUITestCase {
    func testSettingsShowsICloudSyncRow() {
        launch(.seeded)
        tab("More").tap()
        app.staticTexts["Settings"].tap()
        let row = app.switches["iCloud Sync (Pro)"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertFalse(row.isEnabled)
        app.swipeUp()
        snap("30-settings-icloud-sync")
    }
}
