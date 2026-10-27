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
        let add = app.buttons["Add all chapters to Library"]
        XCTAssertTrue(add.exists)
        snap("60-series-extras")

        // Adding every chapter queues the downloads; the button then reads In Library.
        add.tap()
        XCTAssertTrue(app.buttons["In Library"].waitForExistence(timeout: 20))
        snap("61-series-in-library")
    }

    func testSeriesWithoutMetadataHidesExtras() {
        openSeries("Another Series")
        XCTAssertTrue(app.buttons["Add all chapters to Library"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Mika Sato"].exists)
        XCTAssertFalse(app.staticTexts["Mystery"].exists)
    }

    func testDarkMode() {
        openSeries("Fixture Series", dark: true)
        XCTAssertTrue(app.staticTexts["Mystery"].waitForExistence(timeout: 10))
        snap("62-series-extras-dark")
    }
}
