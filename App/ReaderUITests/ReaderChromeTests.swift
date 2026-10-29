import XCTest

@MainActor
final class ReaderChromeTests: ReaderUITestCase {
    func testChromeStepButtonsAndSettings() {
        launch(.seeded)
        let card = comicCard("Sample Manga")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        tapRead()
        let first = page(1, of: 8)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        XCTAssertTrue(app.buttons["Back to library"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.sliders["Page"].exists)
        XCTAssertFalse(app.buttons["Previous page"].isEnabled)
        app.buttons["Next page"].tap()
        XCTAssertTrue(page(2, of: 8).waitForExistence(timeout: 5))
        app.buttons["Previous page"].tap()
        XCTAssertTrue(page(1, of: 8).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Reader settings"].exists)
        for label in ["Left to Right, Comics", "Right to Left, Manga", "Vertical, Webtoon", "Display settings"] {
            XCTAssertFalse(app.buttons[label].exists, label)
        }
        app.buttons["Reader settings"].tap()
        for label in ["Reading mode", "General", "Filter", "Left to Right, Comics", "Right to Left, Manga", "Vertical, Webtoon"] {
            XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 5), label)
        }
        app.buttons["General"].tap()
        XCTAssertTrue(app.switches["Keep screen on"].waitForExistence(timeout: 5))
        app.buttons["Filter"].tap()
        XCTAssertTrue(app.sliders["Brightness"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["Night light"].exists)
        XCTAssertFalse(app.sliders["Warmth"].exists)
        snap("26-reader-chrome")
    }
}
