import XCTest

@MainActor
final class SavedSeriesTests: ReaderUITestCase {
    private func openFixtureSeries() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        tab("Browse").tap()
        app.buttons["Fixture Komga, komga.test"].tap()
        app.buttons["Fixture Manga"].tap()
        let series = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()
    }

    func testSavedSeriesAppearsInLibraryAndReopens() {
        openFixtureSeries()
        app.buttons["Add to Library"].tap()
        XCTAssertTrue(app.buttons["In Library"].waitForExistence(timeout: 5))

        tab("Library").tap()
        XCTAssertTrue(app.staticTexts["Saved Series"].waitForExistence(timeout: 10))
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(row.exists)
        snap("80-saved-series-library")

        row.tap()
        XCTAssertTrue(app.buttons["In Library"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Fixture Volume 1, Unread"].waitForExistence(timeout: 10))
        snap("81-saved-series-reopened")
    }

    func testStreamedChapterShowsInHistory() {
        openFixtureSeries()
        let first = app.buttons["Fixture Volume 1, Unread"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        XCTAssertTrue(page(1, of: 3).waitForExistence(timeout: 15))
        revealReaderChrome()
        app.buttons["Close"].tap()

        tab("History").tap()
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        XCTAssertTrue(entry.label.contains("Fixture Volume 1"))
        snap("82-streamed-chapter-history")

        entry.tap()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 10))
    }
}
