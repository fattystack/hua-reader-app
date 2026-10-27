import XCTest

@MainActor
final class MoreLikeThisTests: ReaderUITestCase {
    private func openSeries(_ prefix: String, dark: Bool = false) {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (dark ? ["-appearance", "dark"] : [])
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        tab("Browse").tap()
        app.buttons["Fixture Komga, komga.test"].tap()
        app.buttons["Fixture Manga"].tap()
        let series = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()
    }

    func testShelfShowsSimilarSeriesAndOpensOne() {
        openSeries("Fixture Series")
        let shelf = app.staticTexts["More Like This"]
        XCTAssertTrue(shelf.waitForExistence(timeout: 10))
        let companion = app.buttons["Companion Series"]
        XCTAssertTrue(companion.exists)
        XCTAssertFalse(app.buttons["Sports Series"].exists)
        app.swipeUp()
        snap("70-more-like-this")
        companion.tap()
        XCTAssertTrue(app.navigationBars["Companion Series"].waitForExistence(timeout: 10))
    }

    func testShelfHiddenWithoutMatches() {
        openSeries("Another Series")
        XCTAssertTrue(app.buttons["Add all chapters to Library"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["More Like This"].waitForExistence(timeout: 2))
    }

    func testDarkMode() {
        openSeries("Fixture Series", dark: true)
        XCTAssertTrue(app.buttons["Companion Series"].waitForExistence(timeout: 10))
        app.swipeUp()
        snap("71-more-like-this-dark")
    }
}
