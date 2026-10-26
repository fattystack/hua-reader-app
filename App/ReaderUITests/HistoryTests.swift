import XCTest

@MainActor
final class HistoryTests: ReaderUITestCase {
    func testContinueReadingResumesOnSavedPage() {
        launch(.seededWithHistory)
        tab("History").tap()

        XCTAssertTrue(app.staticTexts["Continue Reading"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Page 4 of 8"].exists)
        XCTAssertTrue(app.staticTexts["Yesterday"].exists)
        XCTAssertTrue(app.staticTexts["Finished"].exists)
        snap("14-history-continue")

        app.buttons["Resume Sample Manga"].tap()
        XCTAssertTrue(page(4, of: 8).waitForExistence(timeout: 10))
        snap("15-history-resumed-reader")
    }

    func testSwipeToRemoveAndClear() {
        launch(.seededWithHistory)
        tab("History").tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sample Webtoon")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.swipeLeft()
        let remove = app.buttons["Remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        snap("16-history-swipe")
        remove.tap()
        XCTAssertFalse(row.waitForExistence(timeout: 2))

        app.buttons["Clear"].tap()
        app.buttons["Clear History"].tap()
        XCTAssertTrue(app.staticTexts["No reading history"].waitForExistence(timeout: 5))

        // Clearing history must not reset Library progress.
        tab("Library").tap()
        let finished = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Finished")).firstMatch
        XCTAssertTrue(finished.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Sample Manga", "New")).firstMatch.exists)
    }
}
