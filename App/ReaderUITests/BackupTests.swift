import XCTest

@MainActor
final class BackupTests: ReaderUITestCase {
    func testBackupsSection() {
        launch(.seeded)
        tab("More").tap()
        app.staticTexts["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Default reading mode"].waitForExistence(timeout: 5))
        let create = app.buttons["Create backup"]
        for _ in 0..<4 where !create.isHittable { app.swipeUp() }
        XCTAssertTrue(create.isHittable)
        XCTAssertTrue(app.buttons["Restore backup"].exists)
        snap("30-backups")
    }
}
