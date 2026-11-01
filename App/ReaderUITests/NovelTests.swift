import XCTest

/// Light novels live behind More > Labs. `-UITestSeedNovel` turns the switch on and adds a three-chapter EPUB.
@MainActor
final class NovelTests: ReaderUITestCase {
    /// The centre tap toggles the bars, so only tap when they are hidden.
    private func showChrome() {
        if !app.buttons["Reader settings"].exists { revealReaderChrome() }
        XCTAssertTrue(app.buttons["Reader settings"].waitForExistence(timeout: 5))
    }

    private func launchWithNovel() {
        app.launchArguments = ["-UITestSeedNovel", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
    }

    /// The Library opens on Manga; novels are on the other side of the switch.
    private func librarySide(_ name: String) -> XCUIElement {
        app.segmentedControls.buttons[name]
    }

    private func showNovels() {
        let novels = librarySide("Novels")
        XCTAssertTrue(novels.waitForExistence(timeout: 10))
        novels.tap()
    }

    func testLabsSwitchIsOffByDefault() {
        launch(.seeded)
        tab("More").tap()
        let labs = app.buttons["Labs"]
        XCTAssertTrue(labs.waitForExistence(timeout: 5))
        labs.tap()
        let toggle = app.switches["labs-novels"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        snap("70-labs")
    }

    func testNovelOpensInTheTextReader() {
        launchWithNovel()
        showNovels()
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
        XCTAssertTrue(app.staticTexts["Reading"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Turn pages"].isSelected)
        app.buttons["Night theme"].tap()
        app.buttons["Larger text"].tap()
        snap("73-novel-text-sheet")
        app.buttons["All chapters"].tap()
        let second = app.buttons["Chapter 2: The Long Road"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        snap("74-novel-chapters")
        second.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10))
        showChrome()
        app.buttons["Back to library"].tap()
        XCTAssertTrue(app.buttons["read-button"].waitForExistence(timeout: 5))
    }

    /// With Light novels on, the Library shows manga or novels, never both, and stays on the side last picked.
    func testLibrarySwitchesBetweenMangaAndNovels() {
        launchWithNovel()
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 10))
        XCTAssertTrue(librarySide("Manga").isSelected)
        XCTAssertFalse(comicCard("Sample Novel").exists)

        showNovels()
        XCTAssertTrue(comicCard("Sample Novel").waitForExistence(timeout: 5))
        XCTAssertTrue(librarySide("Novels").isSelected)
        XCTAssertFalse(comicCard("Sample Manga").exists)
        snap("75-library-novels")

        // Search stays on the side showing.
        let search = revealLibrarySearch()
        search.tap()
        search.typeText("Sample")
        XCTAssertTrue(comicCard("Sample Novel").waitForExistence(timeout: 5))
        XCTAssertFalse(comicCard("Sample Manga").exists)

        // Relaunch without reset: the side picked must persist.
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(comicCard("Sample Novel").waitForExistence(timeout: 10))
        XCTAssertFalse(comicCard("Sample Manga").exists)

        librarySide("Manga").tap()
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 5))
        XCTAssertFalse(comicCard("Sample Novel").exists)
    }
}
