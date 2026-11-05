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
        // Sample Manga reads right to left, so the slider follows: the thumb starts at the right end and the last page is
        // at the left. Dragging by coordinates keeps the test independent of how XCTest locates a mirrored thumb.
        let slider = app.sliders["Page"]
        let leftEnd = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.5))
        let rightEnd = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5))
        rightEnd.press(forDuration: 0.1, thenDragTo: leftEnd)
        XCTAssertTrue(page(8, of: 8).waitForExistence(timeout: 5))
        leftEnd.press(forDuration: 0.1, thenDragTo: rightEnd)
        XCTAssertTrue(page(1, of: 8).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Reader settings"].exists)
        XCTAssertTrue(app.buttons["Bookmark page"].exists)
        for label in ["Left to right", "Right to left", "Vertical", "Webtoon", "Previous chapter", "Next chapter"] {
            XCTAssertFalse(app.buttons[label].exists, label)
        }
        // One row of three pieces: the bookmark disc, the slider pill, the settings disc.
        let bar = app.buttons["Bookmark page"].frame.union(app.buttons["Reader settings"].frame)
        XCTAssertTrue(bar.contains(app.sliders["Page"].frame), "the slider sits between the two buttons")
        XCTAssertEqual(app.buttons["Bookmark page"].frame.midY, app.buttons["Reader settings"].frame.midY, accuracy: 1)
        // The bar is 20pt in from each side. The bookmark button fills its 60pt disc; the settings button is 44pt, 8pt inside its disc.
        XCTAssertEqual(app.buttons["Bookmark page"].frame.height, 60, accuracy: 1)
        XCTAssertEqual(app.buttons["Bookmark page"].frame.minX, 20, accuracy: 1)
        XCTAssertEqual(app.buttons["Reader settings"].frame.maxX, app.windows.firstMatch.frame.width - 28, accuracy: 1)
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
        for label in ["Left to right", "Right to left", "Vertical", "Webtoon", "Fit screen", "Fit width", "Original",
                      "Black background", "Gray background", "White background", "All chapters", "Done"] {
            XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 5), label)
        }
        XCTAssertTrue(app.staticTexts["Reading"].exists)
        XCTAssertTrue(app.buttons["Right to left"].isSelected)
        XCTAssertFalse(app.buttons["Left to right"].isSelected)
        XCTAssertTrue(app.buttons["Fit screen"].isSelected)
        XCTAssertTrue(app.buttons["Black background"].isSelected)
        XCTAssertTrue(app.sliders["Brightness"].exists)
        XCTAssertEqual(app.switches["Crop borders"].value as? String, "0")
        XCTAssertEqual(app.switches["Night light"].value as? String, "0")
        XCTAssertFalse(app.sliders["Page"].exists) // the page bar hides while the sheet is open
        // Chapter jumps are the bottom bar's arrows, and the other defaults live in More > Reader.
        XCTAssertFalse(app.buttons["Previous chapter"].exists)
        XCTAssertFalse(app.buttons["Next chapter"].exists)
        XCTAssertFalse(app.buttons["More settings"].exists)
        XCTAssertFalse(app.buttons["Bookmarks"].exists) // nothing bookmarked yet
        // Top to bottom: mode tiles, brightness, the card, chapters, the footer.
        XCTAssertLessThan(app.buttons["Webtoon"].frame.maxY, app.sliders["Brightness"].frame.minY)
        XCTAssertLessThan(app.sliders["Brightness"].frame.maxY, app.buttons["Fit screen"].frame.minY)
        XCTAssertLessThan(app.buttons["Fit screen"].frame.maxY, app.buttons["Black background"].frame.minY)
        XCTAssertLessThan(app.buttons["Black background"].frame.maxY, app.switches["Crop borders"].frame.minY)
        XCTAssertLessThan(app.switches["Crop borders"].frame.maxY, app.switches["Night light"].frame.minY)
        XCTAssertLessThan(app.switches["Night light"].frame.maxY, app.buttons["All chapters"].frame.minY)
        XCTAssertLessThan(app.buttons["All chapters"].frame.maxY, app.staticTexts["Saved for Sample Manga only"].frame.minY)
        snap("26-reader-quick-sheet")

        // Each control changes the page behind the sheet and is remembered for the series.
        app.buttons["White background"].tap()
        XCTAssertTrue(app.buttons["White background"].isSelected)
        app.buttons["Fit width"].tap()
        XCTAssertTrue(app.buttons["Fit width"].isSelected)
        app.switches["Crop borders"].tap()
        XCTAssertEqual(app.switches["Crop borders"].value as? String, "1")
        snap("28-reader-quick-sheet-changed")
        dismissReaderSheet()
        XCTAssertTrue(app.sliders["Page"].waitForExistence(timeout: 5))
        app.buttons["Reader settings"].tap()
        XCTAssertTrue(app.buttons["White background"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["White background"].isSelected)
        XCTAssertTrue(app.buttons["Fit width"].isSelected)
        XCTAssertEqual(app.switches["Crop borders"].value as? String, "1")
        app.buttons["Black background"].tap()
        app.buttons["Fit screen"].tap()
        app.switches["Crop borders"].tap()

        // Night light is the app-wide switch, so it stays on when the sheet is reopened.
        app.switches["Night light"].tap()
        XCTAssertEqual(app.switches["Night light"].value as? String, "1")
        dismissReaderSheet()
        XCTAssertTrue(app.sliders["Page"].waitForExistence(timeout: 5))
        app.buttons["Reader settings"].tap()
        XCTAssertTrue(app.switches["Night light"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["Night light"].value as? String, "1")
        app.switches["Night light"].tap()
        XCTAssertEqual(app.switches["Night light"].value as? String, "0")
        dismissReaderSheet()
    }

    func testAllChaptersListsTheSeries() {
        app.launchArguments = ["-UITestSeedLibrary", "-UITestMigrate", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        let card = comicCard("Fixture Series (Scanlated)")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        // Two chapters on this device make the card a series, so it opens the chapter list; a chapter opens the page with Read.
        let chapter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Vol. 1 (Scan)'")).firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout: 10))
        chapter.tap()
        tapRead()
        let first = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Page '")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Reader settings"].waitForExistence(timeout: 5))
        app.buttons["Reader settings"].tap()
        XCTAssertTrue(app.buttons["All chapters"].waitForExistence(timeout: 5))
        app.buttons["All chapters"].tap()
        XCTAssertTrue(app.navigationBars["Chapters"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Fixture Vol. 1 (Scan)"].exists)
        XCTAssertTrue(app.buttons["Fixture Vol. 2 (Scan)"].exists)
        snap("29-reader-all-chapters")
        dismissReaderSheet()
    }
}
