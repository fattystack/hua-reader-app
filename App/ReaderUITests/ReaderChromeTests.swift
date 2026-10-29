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
        XCTAssertFalse(app.buttons["Previous page"].exists)
        XCTAssertFalse(app.buttons["Next page"].exists)
        app.sliders["Page"].adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(page(8, of: 8).waitForExistence(timeout: 5))
        app.sliders["Page"].adjust(toNormalizedSliderPosition: 0)
        XCTAssertTrue(page(1, of: 8).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Reader settings"].exists)
        for label in ["Left to right", "Right to left", "Paged", "Strip"] {
            XCTAssertFalse(app.buttons[label].exists, label)
        }
    }

    func testReaderSheetAndAllSettings() {
        launch(.seeded)
        let card = comicCard("Sample Manga")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        tapRead()
        let first = page(1, of: 8)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.sliders["Page"].waitForExistence(timeout: 5))

        app.buttons["Reader settings"].tap()
        for label in ["Paged", "Strip", "Right to left", "Left to right", "All reader settings"] {
            XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 5), label)
        }
        XCTAssertTrue(app.buttons["Paged"].isSelected)
        XCTAssertTrue(app.buttons["Right to left"].isSelected)
        XCTAssertTrue(app.sliders["Brightness"].exists)
        XCTAssertFalse(app.switches["Night light"].exists)
        XCTAssertFalse(app.sliders["Page"].exists) // the page bar hides while the sheet is open
        snap("26-reader-quick-sheet")
        app.buttons["All reader settings"].tap()
        XCTAssertTrue(app.switches["Keep screen on"].waitForExistence(timeout: 5))
        for (row, value) in [("Mode", "Automatic"), ("Direction", "Right to left"), ("Scale", "Fit screen"),
                             ("Tap zones", "Left and right"), ("Side padding", "0%"), ("Background", "Black")] {
            XCTAssertEqual(app.buttons[row].value as? String, value, row)
        }
        XCTAssertEqual(app.switches["Crop borders"].value as? String, "0")
        XCTAssertEqual(app.switches["Keep screen on"].value as? String, "1")
        XCTAssertFalse(app.sliders["Brightness"].exists)
        XCTAssertTrue(app.switches["Night light"].exists)
        XCTAssertFalse(app.sliders["Warmth"].exists)
        snap("27-reader-all-settings")
    }
}
