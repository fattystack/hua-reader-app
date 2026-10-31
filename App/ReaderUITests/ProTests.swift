import XCTest

@MainActor
final class ProTests: ReaderUITestCase {
    private func launchBrowse(_ state: String) {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", state, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
    }

    func testSecondServerShowsPaywallWhenFree() {
        launchBrowse("-UITestFree")
        tab("Browse").tap()
        XCTAssertTrue(app.buttons["Fixture Library, opds.test"].waitForExistence(timeout: 10))
        app.buttons["Add Server"].tap()
        XCTAssertTrue(app.staticTexts["Reader Pro"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Restore Purchases"].exists)
        XCTAssertFalse(app.navigationBars["Add Server"].exists)
        _ = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Yearly'")).firstMatch.waitForExistence(timeout: 10)
        snap("30-paywall")
    }

    func testProAddsSecondServer() {
        launchBrowse("-UITestPro")
        tab("Browse").tap()
        XCTAssertTrue(app.buttons["Fixture Library, opds.test"].waitForExistence(timeout: 10))
        app.buttons["Add Server"].tap()
        XCTAssertTrue(app.navigationBars["Add Server"].waitForExistence(timeout: 10))
    }

    func testSettingsRow() {
        launchBrowse("-UITestFree")
        tab("More").tap()
        app.buttons["Advanced"].tap()
        app.staticTexts["About"].tap()
        XCTAssertTrue(app.buttons["Reader Pro, Free"].waitForExistence(timeout: 10) || app.staticTexts["Free"].exists)
        snap("31-settings-pro-row")
    }
}
