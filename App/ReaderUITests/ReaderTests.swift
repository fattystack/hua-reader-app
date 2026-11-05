import XCTest

@MainActor
final class ReaderTests: ReaderUITestCase {
    private func open(_ title: String, pages: Int) -> XCUIElement {
        launch(.seeded)
        let card = comicCard(title)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        tapRead()
        let first = page(1, of: pages)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        return first
    }

    private func tapZone(_ element: XCUIElement, x: Double) {
        element.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
    }

    private var settingsButton: XCUIElement { app.buttons["Reader settings"] }

    func testRTLTapZones() {
        let first = open("Sample Manga", pages: 8)
        // Right to left: the left zone goes forward, the right zone goes back.
        tapZone(first, x: 0.1)
        XCTAssertTrue(page(2, of: 8).waitForExistence(timeout: 5))
        snap("20-reader-rtl-tap-left")
        tapZone(page(2, of: 8), x: 0.9)
        XCTAssertTrue(page(1, of: 8).waitForExistence(timeout: 5))

        tapZone(page(1, of: 8), x: 0.5)
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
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
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        XCTAssertTrue(page(1, of: 4).exists)
        snap("21-reader-zoomed-overlay")
    }

    func testWebtoonStartsAtTop() {
        let first = open("Sample Webtoon", pages: 5)
        XCTAssertLessThan(first.frame.minY, 5)
        snap("22-reader-webtoon-top")
    }

    /// Before the fix the strip's first layout reported page 1 ahead of the scroll to the saved page, so a webtoon
    /// always reopened at the top and saved page 1 over the page it was left on.
    func testWebtoonReopensOnThePageLeftOff() {
        _ = open("Sample Webtoon", pages: 5)
        app.swipeUp()
        app.swipeUp()
        sleep(1) // let the strip coast to a stop
        let marker = app.frame.height / 3
        let left = (1...5).first { number in
            let frame = page(number, of: 5).frame
            return page(number, of: 5).exists && frame.minY <= marker && frame.maxY > marker
        }
        guard let left, left > 1 else { return XCTFail("the swipes moved past the first page") }

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Back to library"].waitForExistence(timeout: 5))
        app.buttons["Back to library"].tap()
        XCTAssertTrue(app.buttons["Back to library"].waitForNonExistence(timeout: 5))
        tapRead()

        let reopened = page(left, of: 5)
        XCTAssertTrue(reopened.waitForExistence(timeout: 10))
        sleep(1) // past the strip's landing window
        XCTAssertLessThanOrEqual(reopened.frame.minY, marker, "page \(left) is where the strip reopened")
        XCTAssertGreaterThan(reopened.frame.maxY, marker, "page \(left) is where the strip reopened")
        snap("22-reader-webtoon-reopened")
    }

    func testOverlayControlsAndPersistedMode() {
        let first = open("Sample Webtoon", pages: 5)
        first.tap()
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.tap()
        let ltr = app.buttons["Left to right"]
        XCTAssertTrue(ltr.waitForExistence(timeout: 5))
        ltr.tap()
        XCTAssertTrue(ltr.isSelected)
        snap("23-reader-overlay-controls")

        app.buttons["More settings"].tap()
        XCTAssertTrue(app.switches["Keep screen on"].waitForExistence(timeout: 5))
        pick("White", in: "Background")
        snap("25-reader-display-sheet")
        pick("Black", in: "Background")

        let night = app.switches["Night light"]
        XCTAssertTrue(night.waitForExistence(timeout: 5))
        XCTAssertEqual(night.value as? String, "0")
        night.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() // the switch, not the label
        XCTAssertTrue(app.sliders["Warmth"].waitForExistence(timeout: 5))

        dismissReaderSheet()
        XCTAssertTrue(app.buttons["Back to library"].waitForExistence(timeout: 5))
        app.buttons["Back to library"].tap()
        XCTAssertTrue(app.buttons["Back to library"].waitForNonExistence(timeout: 5))
        tapRead() // back on the detail screen
        let reopened = page(1, of: 5)
        XCTAssertTrue(reopened.waitForExistence(timeout: 10))
        tapZone(reopened, x: 0.5)
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.tap()
        XCTAssertTrue(ltr.waitForExistence(timeout: 5))
        snap("24-reader-mode-reopened")
        XCTAssertTrue(ltr.isSelected)
        app.buttons["More settings"].tap()
        XCTAssertTrue(app.switches["Night light"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["Night light"].value as? String, "1")
        app.switches["Night light"].coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
    }

    /// Chooses `option` from a settings row's menu.
    private func pick(_ option: String, in row: String) {
        app.buttons[row].tap()
        let item = app.buttons[option]
        XCTAssertTrue(item.waitForExistence(timeout: 5), option)
        item.tap()
        XCTAssertTrue(app.buttons[row].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons[row].value as? String, option)
    }
}
