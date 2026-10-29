import XCTest

@MainActor
final class StatisticsTests: ReaderUITestCase {
    func testStatisticsFromMore() {
        launch(.seededWithHistory)
        tab("More").tap()
        app.buttons["more-library"].tap()
        app.buttons["Statistics"].tap()
        XCTAssertTrue(app.staticTexts["Most recently read"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Comics in library"].exists)
        snap("50-statistics")
    }

    func testStatisticsEmptyState() {
        launch(.seeded)
        tab("More").tap()
        app.buttons["more-library"].tap()
        app.buttons["Statistics"].tap()
        XCTAssertTrue(app.staticTexts["No reading yet"].waitForExistence(timeout: 10))
        snap("51-statistics-empty")
    }
}
