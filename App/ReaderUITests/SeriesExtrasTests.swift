import XCTest

@MainActor
final class SeriesExtrasTests: ReaderUITestCase {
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

    func testHeaderActionsAndGenres() {
        openSeries("Fixture Series")
        XCTAssertTrue(app.staticTexts["Mika Sato"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Ongoing · Fixture Komga"].exists)
        XCTAssertTrue(app.staticTexts["Mystery"].exists)
        XCTAssertTrue(app.buttons["Share Fixture Series"].exists)
        let add = app.buttons["Add to Library"]
        XCTAssertTrue(add.exists)
        snap("60-series-extras")

        // The heart saves the series only; downloads stay a separate action.
        add.tap()
        XCTAssertTrue(app.buttons["In Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Download Fixture Volume 1"].exists)
        snap("61-series-in-library")
    }

    func testSeriesWithoutMetadataHidesExtras() {
        openSeries("Another Series")
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Mika Sato"].exists)
        XCTAssertFalse(app.staticTexts["Mystery"].exists)
    }

    func testDarkMode() {
        openSeries("Fixture Series", dark: true)
        XCTAssertTrue(app.staticTexts["Mystery"].waitForExistence(timeout: 10))
        snap("62-series-extras-dark")
    }
}
