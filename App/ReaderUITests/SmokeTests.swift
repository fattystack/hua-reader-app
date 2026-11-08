import XCTest

@MainActor
final class SmokeTests: ReaderUITestCase {
    func testEmptyLibrary() {
        launch(.empty)
        XCTAssertTrue(app.staticTexts["Your library is empty"].waitForExistence(timeout: 10))
        snap("01-library-empty")
    }

    func testSeededLibraryAndSearch() {
        launch(.seeded)
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 10))
        XCTAssertTrue(comicCard("Sample Webtoon").exists)
        XCTAssertTrue(comicCard("A Very Long Title").exists)
        snap("02-library-seeded")

        let search = revealLibrarySearch()
        search.tap()
        search.typeText("webtoon")
        XCTAssertTrue(comicCard("Sample Webtoon").waitForExistence(timeout: 5))
        XCTAssertFalse(comicCard("Sample Manga").exists)
        snap("03-library-search")

        search.clearText()
        search.typeText("zzzz")
        XCTAssertTrue(app.staticTexts["No Results for “zzzz”"].waitForExistence(timeout: 5))

        // Cancel clears the search and drops the keyboard; the field stays where it was, under the title.
        let frame = search.frame
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 5))
        XCTAssertTrue(search.exists)
        XCTAssertEqual(search.frame.minY, frame.minY, accuracy: 0.5)
        XCTAssertTrue(app.navigationBars.buttons["library-section"].exists)
    }

    func testReaderPagingAndModes() {
        launch(.seeded)
        let card = comicCard("Sample Manga")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        tapRead()

        let first = page(1, of: 8)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        snap("04-reader-rtl-page1")

        // Right to left: swiping right moves forward.
        first.swipeRight()
        XCTAssertTrue(page(2, of: 8).waitForExistence(timeout: 5))
        snap("05-reader-rtl-page2")

    }

    func testWebtoonReaderAndModeSwitch() {
        launch(.seeded)
        let card = comicCard("Sample Webtoon")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        tapRead()
        let first = page(1, of: 5)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        snap("06-reader-webtoon")

        // A center tap is the menu zone and shows the reader controls. Reading mode lives in the settings sheet.
        first.tap()
        let settings = app.buttons["Reader settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let manga = app.buttons["Right to left"]
        XCTAssertTrue(manga.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Webtoon"].isSelected)
        snap("07-reader-settings")
        // One tile per mode. Right to left is the manga order.
        manga.tap()
        XCTAssertTrue(manga.isSelected)
        XCTAssertFalse(app.buttons["Webtoon"].isSelected)
        snap("08-reader-mode-rtl")
        dismissReaderSheet()

        let back = app.buttons["Back to library"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(app.buttons["read-button"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
    }

    func testTabs() {
        launch(.seeded)
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 10))

        openUpdates()
        XCTAssertTrue(app.staticTexts["No updates"].waitForExistence(timeout: 5))
        snap("09-updates")
        closeUpdates()

        openHistory()
        XCTAssertTrue(app.staticTexts["No reading history"].waitForExistence(timeout: 5))
        snap("10-history")

        tab("Browse").tap()
        XCTAssertTrue(app.staticTexts["Manga sources"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["browse-tab-extensions"].exists)
        XCTAssertTrue(app.buttons["browse-tab-migrate"].exists)
        XCTAssertFalse(app.buttons["Browse actions"].exists, "Migrate is a tab now, not in a ⋯ menu")
        snap("11-browse")

        tab("More").tap()
        XCTAssertTrue(app.buttons["Advanced"].waitForExistence(timeout: 5))
        snap("12-more")

        app.buttons["Advanced"].tap()
        app.staticTexts["About"].tap()
        app.staticTexts["Credits"].tap()
        XCTAssertTrue(app.navigationBars["Credits"].waitForExistence(timeout: 5))
        snap("13-credits")
    }
}

@MainActor
private extension XCUIElement {
    func clearText() {
        guard let text = value as? String, !text.isEmpty else { return }
        typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count))
    }
}
