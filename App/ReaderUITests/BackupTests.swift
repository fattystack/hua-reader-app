import XCTest

@MainActor
final class BackupTests: ReaderUITestCase {
    func testBackupsSection() {
        launch(.seeded)
        tab("More").tap()
        app.buttons["Backup & restore"].tap()
        XCTAssertTrue(app.navigationBars["Backup & restore"].waitForExistence(timeout: 5))
        let create = app.buttons["Create backup"]
        for _ in 0..<4 where !create.isHittable { app.swipeUp() }
        XCTAssertTrue(create.isHittable)
        XCTAssertTrue(app.buttons["Restore backup"].exists)
        snap("30-backups")
    }

    /// Create backup saves straight into the Backups folder: no file picker, then an alert that says where.
    func testCreateBackupSavesWithoutAPicker() {
        launch(.seeded)
        tab("More").tap()
        app.buttons["Backup & restore"].tap()
        let create = app.buttons["Create backup"]
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        for _ in 0..<4 where !create.isHittable { app.swipeUp() }
        create.tap()
        let alert = app.alerts["Backups"]
        XCTAssertTrue(alert.waitForExistence(timeout: 30))
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "› Mango Reader › Backups")).firstMatch.exists)
        XCTAssertTrue(alert.buttons["Show in Files"].exists)
        snap("31-backup-saved")
        alert.buttons["OK"].tap()
    }
}
