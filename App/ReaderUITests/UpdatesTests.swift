import XCTest

@MainActor
final class UpdatesTests: ReaderUITestCase {
    func testUpdatesListGroupsByDayAndOpensTheFeed() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-UITestSeedUpdates", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        let bell = app.buttons["Updates"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 10))
        XCTAssertEqual(bell.value as? String, "New chapters")
        openUpdates()
        XCTAssertTrue(app.staticTexts["Today"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Yesterday"].exists)
        XCTAssertTrue(app.staticTexts["Checked 5 minutes ago"].exists)
        XCTAssertFalse(app.staticTexts["No updates"].exists)
        snap("30-updates-list")

        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Chapter One'")).firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Chapter Two'")).firstMatch
            .waitForExistence(timeout: 10))

        // Seen: back in Library, the bell no longer carries the new-chapters dot.
        app.navigationBars.buttons.firstMatch.tap()
        closeUpdates()
        XCTAssertTrue(app.buttons["Updates"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertNotEqual(app.buttons["Updates"].firstMatch.value as? String, "New chapters")
    }
}
