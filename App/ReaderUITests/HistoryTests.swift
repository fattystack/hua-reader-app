import XCTest

@MainActor
final class HistoryTests: ReaderUITestCase {
    func testRowResumesOnSavedPage() {
        launch(.seededWithHistory)
        openHistory()

        let resume = row("Sample Manga")
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        XCTAssertTrue(resume.label.contains("Page 4 of 8"))
        XCTAssertTrue(app.staticTexts["Yesterday"].exists)
        XCTAssertTrue(row("Sample Webtoon").label.contains("Finished"))
        XCTAssertFalse(app.buttons["Check for updates"].exists)
        snap("14-history-rows")

        resume.tap()
        XCTAssertTrue(page(4, of: 8).waitForExistence(timeout: 10))
        snap("15-history-resumed-reader")
    }

    func testSwipeToRemoveAndClear() {
        launch(.seededWithHistory)
        openHistory()
        let webtoon = row("Sample Webtoon")
        XCTAssertTrue(webtoon.waitForExistence(timeout: 10))
        webtoon.swipeLeft()
        let remove = app.buttons["Remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        snap("16-history-swipe")
        remove.tap()
        XCTAssertTrue(webtoon.waitForNonExistence(timeout: 5))

        app.buttons["History actions"].tap()
        snap("17-history-menu")
        app.buttons["Clear history"].tap()
        app.buttons["Clear history"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No reading history"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["History actions"].exists)

        // Clearing history must not reset Library progress.
        tab("Library").tap()
        let finished = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Finished")).firstMatch
        XCTAssertTrue(finished.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Sample Manga", "New")).firstMatch.exists)
    }

    private func row(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }
}
