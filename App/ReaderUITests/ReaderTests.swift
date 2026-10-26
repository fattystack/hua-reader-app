import XCTest

@MainActor
final class ReaderTests: ReaderUITestCase {
    private func open(_ title: String, pages: Int) -> XCUIElement {
        launch(.seeded)
        let card = comicCard(title)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let first = page(1, of: pages)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        return first
    }

    private func tapZone(_ element: XCUIElement, x: Double) {
        element.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
    }

    private var settingsSheet: XCUIElement { app.switches["Keep screen on"] }

    func testRTLTapZones() {
        let first = open("Sample Manga", pages: 8)
        // Right to left: the left zone goes forward, the right zone goes back.
        tapZone(first, x: 0.1)
        XCTAssertTrue(page(2, of: 8).waitForExistence(timeout: 5))
        snap("20-reader-rtl-tap-left")
        tapZone(page(2, of: 8), x: 0.9)
        XCTAssertTrue(page(1, of: 8).waitForExistence(timeout: 5))

        tapZone(page(1, of: 8), x: 0.5)
        XCTAssertTrue(settingsSheet.waitForExistence(timeout: 5))
    }

    func testLTRTapZones() {
        let first = open("A Very Long Title", pages: 4)
        tapZone(first, x: 0.9)
        XCTAssertTrue(page(2, of: 4).waitForExistence(timeout: 5))
        tapZone(page(2, of: 4), x: 0.1)
        XCTAssertTrue(page(1, of: 4).waitForExistence(timeout: 5))
    }

    func testDoubleTapZoomHoldsPage() {
        let first = open("A Very Long Title", pages: 4)
        first.doubleTap()
        // While zoomed, a side tap opens the overlay instead of turning the page.
        sleep(1)
        tapZone(first, x: 0.9)
        XCTAssertTrue(settingsSheet.waitForExistence(timeout: 5))
        XCTAssertTrue(page(1, of: 4).exists)
        snap("21-reader-zoomed-overlay")
    }

    func testWebtoonStartsAtTop() {
        let first = open("Sample Webtoon", pages: 5)
        XCTAssertLessThan(first.frame.minY, 5)
        snap("22-reader-webtoon-top")
    }

    func testOverlayControlsAndPersistedMode() {
        let first = open("Sample Webtoon", pages: 5)
        first.tap()
        XCTAssertTrue(settingsSheet.waitForExistence(timeout: 5))
        XCTAssertTrue(app.sliders["Brightness"].exists)
        XCTAssertTrue(app.buttons["White"].exists)
        app.buttons["White"].tap()
        app.swipeUp() // expands the sheet so the reading modes are on screen
        app.buttons["Left to Right, Comics"].tap()
        XCTAssertTrue(app.buttons["Left to Right, Comics"].isSelected)
        snap("23-reader-overlay-controls")

        // Reset the background pref so other tests stay black, then reopen to check the mode stuck.
        app.swipeDown()
        app.buttons["Black"].tap()
        app.buttons["Back to library"].tap()
        XCTAssertTrue(app.buttons["Back to library"].waitForNonExistence(timeout: 5))
        let card = comicCard("Sample Webtoon")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        let reopened = page(1, of: 5)
        XCTAssertTrue(reopened.waitForExistence(timeout: 10))
        tapZone(reopened, x: 0.5)
        XCTAssertTrue(settingsSheet.waitForExistence(timeout: 5))
        app.swipeUp() // reading mode sits below the display controls
        snap("24-reader-mode-reopened")
        XCTAssertTrue(app.buttons["Left to Right, Comics"].isSelected)
    }
}
