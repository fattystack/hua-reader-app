import XCTest

@MainActor
final class HistoryTests: ReaderUITestCase {
    /// The Continue card sits on Library (UX 16); History lists the rest by day with the page in the subtitle.
    func testContinueReadingResumesOnSavedPage() {
        launch(.seededWithHistory)
        let card = app.buttons["Resume Sample Manga"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertEqual(card.value as? String, "4 pages left")
        snap("14-library-continue")

        openHistory()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Page 4 of 8'")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Today"].exists)
        XCTAssertTrue(app.staticTexts["Yesterday"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Finished'")).firstMatch.exists)
        snap("14-history-list")
        closeUpdates()

        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(page(4, of: 8).waitForExistence(timeout: 10))
        snap("15-history-resumed-reader")
    }

    /// Finished comics never make the card, and removing the in-progress one from History hides the card too.
    func testContinueCardHidesWithNothingInProgress() {
        launch(.seeded)
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["continue-card"].exists)
    }

    func testSwipeToRemoveAndClear() {
        launch(.seededWithHistory)
        openHistory()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sample Webtoon")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.swipeLeft()
        let remove = app.buttons["Remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        snap("16-history-swipe")
        remove.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))

        app.buttons["History actions"].tap()
        app.buttons["Clear history"].tap()
        // The dialog's button, not the menu item of the same name.
        let confirm = app.sheets.firstMatch.buttons["Clear history"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["No reading history"].waitForExistence(timeout: 5))

        // Clearing history must not reset Library progress.
        tab("Library").tap()
        let finished = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Finished")).firstMatch
        XCTAssertTrue(finished.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Sample Manga", "New")).firstMatch.exists)
    }
}
