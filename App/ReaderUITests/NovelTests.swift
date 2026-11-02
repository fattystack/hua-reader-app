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

    /// The Library's title is a menu of Manga and Novels. It reads "Library" with the side showing as its value.
    private var librarySection: XCUIElement { app.buttons["library-section"].firstMatch }

    /// Picks `name` from the title menu.
    private func showSide(_ name: String) {
        XCTAssertTrue(librarySection.waitForExistence(timeout: 10))
        librarySection.tap()
        let item = app.buttons[name].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
    }

    private func showNovels() { showSide("Novels") }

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

    /// With Light novels on, the Library shows manga or novels, never both, and stays on the side last picked. The side
    /// is picked from the title's menu.
    func testLibrarySwitchesBetweenMangaAndNovels() {
        launchWithNovel()
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 10))
        XCTAssertEqual(librarySection.value as? String, "Manga")
        XCTAssertFalse(comicCard("Sample Novel").exists)

        librarySection.tap()
        XCTAssertTrue(app.buttons["Novels"].firstMatch.waitForExistence(timeout: 5))
        snap("76-library-section-menu")
        app.buttons["Novels"].firstMatch.tap()
        XCTAssertTrue(comicCard("Sample Novel").waitForExistence(timeout: 5))
        XCTAssertEqual(librarySection.value as? String, "Novels")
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

        XCTAssertEqual(librarySection.value as? String, "Novels")
        showSide("Manga")
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 5))
        XCTAssertFalse(comicCard("Sample Novel").exists)
    }
}
