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
        guard let left = settledStripPage(), left > 1 else { return XCTFail("the swipes didn't move past the first page") }

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Back to library"].waitForExistence(timeout: 5))
        app.buttons["Back to library"].tap()
        XCTAssertTrue(app.buttons["Back to library"].waitForNonExistence(timeout: 5))
        tapRead()

        XCTAssertTrue(page(left, of: 5).waitForExistence(timeout: 10))
        XCTAssertEqual(settledStripPage(), left, "the strip reopened on the page it was left on")
        snap("22-reader-webtoon-reopened")
    }

    /// The page under the strip's reading line (a third of the way down) once the strip has stopped moving: the same
    /// page at the same place on two looks in a row. Nil when it doesn't stop within the timeout.
    private func settledStripPage(timeout: TimeInterval = 10) -> Int? {
        let marker = app.frame.height / 3
        var last: (number: Int, minY: CGFloat)?
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            var under: (number: Int, minY: CGFloat)?
            for number in 1...5 {
                let element = page(number, of: 5)
                guard element.exists else { continue }
                let frame = element.frame
                if frame.minY <= marker, frame.maxY > marker {
                    under = (number, frame.minY)
                    break
                }
            }
            if let under, let last, under.number == last.number, under.minY == last.minY { return under.number }
            last = under
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return nil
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
