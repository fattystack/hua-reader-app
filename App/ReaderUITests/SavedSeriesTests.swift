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
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(row.exists)
        snap("80-saved-series-library")

        row.tap()
        XCTAssertTrue(app.buttons["In Library"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Fixture Volume 1, Unread"].waitForExistence(timeout: 10))
        snap("81-saved-series-reopened")
    }

    func testNewChaptersBadgeClearsOnceTheSeriesIsOpened() {
        app.launchArguments = [
            "-UITestReset", "-UITestOPDSFixture", "-UITestNewChapters", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(card.label.contains("1 new chapter"), card.label)
        snap("83-library-new-chapters")

        card.tap()
        XCTAssertTrue(app.buttons["Fixture Volume 1, Unread"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let seen = NSPredicate(format: "NOT (label CONTAINS 'new chapter')")
        expectation(for: seen, evaluatedWith: card)
        waitForExpectations(timeout: 5)
    }

    func testStreamedChapterShowsInHistory() {
        openFixtureSeries()
        let first = app.buttons["Fixture Volume 1, Unread"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        XCTAssertTrue(page(1, of: 3).waitForExistence(timeout: 15))
        revealReaderChrome()
        app.buttons["Close"].tap()

        openHistory()
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        XCTAssertTrue(entry.label.contains("Fixture Volume 1"))
        snap("82-streamed-chapter-history")

        // The cover opens the series page.
        app.buttons["Series page, Fixture Series"].tap()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()

        // The rest of the row picks the chapter back up; closing the reader leaves the series page underneath.
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        let readerPage = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES 'Page [0-9]+ of 3'")).firstMatch
        XCTAssertTrue(readerPage.waitForExistence(timeout: 15))
        revealReaderChrome()
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 10))
    }
}
