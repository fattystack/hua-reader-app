import XCTest

/// Light novels live behind More > Labs. `-UITestSeedNovel` turns the switch on and adds a three-chapter EPUB.
@MainActor
final class NovelTests: ReaderUITestCase {
    /// The centre tap toggles the bars, so only tap when they are hidden.
    private func showChrome() {
        if !app.buttons["Chapters"].exists { revealReaderChrome() }
        XCTAssertTrue(app.buttons["Chapters"].waitForExistence(timeout: 5))
    }

    private func launchWithNovel() {
        app.launchArguments = ["-UITestSeedNovel", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
    }

    func testLabsSwitchIsOffByDefault() {
        launch(.seeded)
        tab("More").tap()
        let labs = app.buttons["more-labs"]
        XCTAssertTrue(labs.waitForExistence(timeout: 5))
        labs.tap()
        let toggle = app.switches["labs-novels"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        snap("70-labs")
    }

    func testNovelOpensInTheTextReader() {
        launchWithNovel()
        let card = comicCard("Sample Novel")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        XCTAssertTrue(app.staticTexts["3 chapters"].waitForExistence(timeout: 5))
        tapRead()
        let reader = app.descendants(matching: .any)["novel-reader"].firstMatch
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        // The chapter text is rendered by WebKit; give it a moment before the screenshot.
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10))
        sleep(2)
        snap("71-novel-reader")

        showChrome()
        let settings = app.buttons["Reader settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        snap("72-novel-chrome")

        settings.tap()
        XCTAssertTrue(app.staticTexts["Text & theme"].waitForExistence(timeout: 5))
        app.buttons["Night theme"].tap()
        app.buttons["Larger text"].tap()
        snap("73-novel-text-sheet")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Text & theme"].waitForNonExistence(timeout: 5))

        showChrome()
        app.buttons["Chapters"].tap()
        let second = app.buttons["Chapter 2: The Long Road"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        snap("74-novel-chapters")
        second.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10))
        showChrome()
        app.buttons["Back to library"].tap()
        XCTAssertTrue(app.buttons["read-button"].waitForExistence(timeout: 5))
    }

    func testLibraryFiltersNovels() {
        launchWithNovel()
        XCTAssertTrue(comicCard("Sample Novel").waitForExistence(timeout: 10))
        app.buttons["Filter"].tap()
        let novels = app.buttons["Novels"]
        XCTAssertTrue(novels.waitForExistence(timeout: 5))
        novels.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(comicCard("Sample Novel").waitForExistence(timeout: 5))
        XCTAssertFalse(comicCard("Sample Manga").exists)
        snap("75-library-novels-filter")
    }
}
