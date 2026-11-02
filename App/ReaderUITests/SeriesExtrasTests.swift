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
        XCTAssertTrue(genres.exists, "genres are a row of chips")
        XCTAssertTrue(app.buttons["Download chapters"].exists)
        XCTAssertTrue(app.buttons["Tracking"].exists)
        let add = app.buttons["Add to Library"]
        XCTAssertTrue(add.exists)
        snap("60-series-extras")

        // Share moved into the ⋯ menu with Open in browser, Migrate and Edit categories.
        app.navigationBars.buttons["More"].tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Open in browser"].exists)
        XCTAssertTrue(app.buttons["Migrate"].exists)
        XCTAssertTrue(app.buttons["Edit categories"].exists)
        snap("63-series-more-menu")
        app.buttons["Edit categories"].tap()
        XCTAssertTrue(app.navigationBars["Categories"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()

        // The bookmark saves the series only; downloads stay on the row's swipe.
        add.tap()
        XCTAssertTrue(app.buttons["In Library"].waitForExistence(timeout: 5))
        app.buttons["Fixture Volume 1, Unread"].swipeLeft()
        XCTAssertTrue(app.buttons["Download"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Mark as read"].exists)
        snap("61-series-in-library")
    }

    /// Download opens a panel under the action row with every scope, then a row into the queue.
    func testDownloadPanelListsScopesAndOpensTheQueue() {
        openSeries("Fixture Series")
        let download = app.buttons["Download chapters"]
        XCTAssertTrue(download.waitForExistence(timeout: 10))
        download.tap()
        for title in ["Next chapter", "Next 5 chapters", "Next 10 chapters", "All unread chapters", "All chapters"] {
            XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 5), title)
        }
        snap("64-series-download-panel")
        app.buttons["Download queue"].tap()
        XCTAssertTrue(app.navigationBars["Download queue"].waitForExistence(timeout: 5))
    }

    /// The row of genre chips reads "Genres: Fantasy, Mystery, …" to VoiceOver.
    private var genres: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Genres: '")).firstMatch
    }

    func testSeriesWithoutMetadataHidesExtras() {
        openSeries("Another Series")
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Mika Sato"].exists)
        XCTAssertFalse(genres.exists)
    }

    func testDarkMode() {
        openSeries("Fixture Series", dark: true)
        XCTAssertTrue(genres.waitForExistence(timeout: 10))
        snap("62-series-extras-dark")
    }
}
