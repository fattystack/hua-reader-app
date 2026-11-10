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
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "› Reader › Backups")).firstMatch.exists)
        XCTAssertTrue(alert.buttons["Show in Files"].exists)
        snap("31-backup-saved")
        alert.buttons["OK"].tap()
    }

    /// `-UITestICloudBackup` lets this one launch save to iCloud Drive (other test launches never do). Runs only on a
    /// build with `READER_ICLOUD = YES` on a device or simulator signed in to iCloud Drive, and skips otherwise. It
    /// leaves a real backup in iCloud Drive › Reader › Backups.
    func testCreateBackupSavesToICloudDrive() throws {
        launch(.seeded, extraArguments: ["-UITestICloudBackup"])
        tab("More").tap()
        app.buttons["Backup & restore"].tap()
        let create = app.buttons["Create backup"]
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        for _ in 0..<4 where !create.isHittable { app.swipeUp() }
        create.tap()
        let alert = app.alerts["Backups"]
        XCTAssertTrue(alert.waitForExistence(timeout: 60))
        let text = alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "› Reader › Backups")).firstMatch.label
        // iCloud Drive was there but refused the file: a real failure, not a missing setup.
        XCTAssertFalse(text.contains("iCloud Drive couldn’t take it"), text)
        guard text.contains("iCloud Drive › Reader › Backups") else {
            alert.buttons["OK"].tap()
            throw XCTSkip("Saved on this device: the build has no iCloud entitlement, or iCloud Drive is off. \(text)")
        }
        XCTAssertTrue(alert.buttons["Show in Files"].exists)
        snap("32-backup-saved-icloud")
        alert.buttons["OK"].tap()
    }
}
