import XCTest

@MainActor
final class TrackingTests: ReaderUITestCase {
    private func launch(arguments: [String]) {
        app.launchArguments = ["-UITestReset", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + arguments
        XCUIDevice.shared.orientation = .portrait
        app.launch()
    }

    func testSignInDisabledWhileUnconfigured() {
        launch(arguments: [])
        tab("More").tap()
        app.buttons["Tracking"].tap()
        XCTAssertFalse(app.buttons["Sign In"].isEnabled)
        XCTAssertTrue(app.staticTexts["Tracking needs this app's AniList client to be configured before you can sign in."].exists)
        snap("70-tracking-unconfigured")
    }

    func testLinkAndUnlinkSeries() {
        launch(arguments: ["-UITestOPDSFixture", "-UITestTracking"])
        tab("More").tap()
        app.buttons["Tracking"].tap()
        XCTAssertTrue(app.buttons["Sign Out"].waitForExistence(timeout: 5))
        snap("71-tracking-signed-in")

        tab("Browse").tap()
        app.buttons["Fixture Komga, komga.test"].tap()
        app.buttons["Fixture Manga"].tap()
        let series = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Fixture Series")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()
        let tracking = app.buttons["Tracking"]
        XCTAssertTrue(tracking.waitForExistence(timeout: 10))
        tracking.tap()

        let result = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ashen Tide: Lighthouse Days")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        snap("72-tracking-link-sheet")
        result.tap()
        XCTAssertTrue(app.buttons["Unlink"].waitForExistence(timeout: 5))
        snap("73-tracking-linked")
        app.buttons["Unlink"].tap()
        XCTAssertTrue(result.waitForExistence(timeout: 5))
    }
}
