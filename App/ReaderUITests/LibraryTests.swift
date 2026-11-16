import XCTest

@MainActor
final class LibraryTests: ReaderUITestCase {
    private func launchLarge() {
        app.launchArguments = ["-UITestSeedLarge", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
    }

    func testGridAndListToggle() {
        launch(.seeded)
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 10))
        snap("20-library-grid")
        openLibraryFilter()
        XCTAssertTrue(app.buttons["Display"].waitForExistence(timeout: 5))
        app.buttons["Display"].tap()
        XCTAssertTrue(app.buttons["List"].waitForExistence(timeout: 5))
        app.buttons["List"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "On this iPhone")).firstMatch.waitForExistence(timeout: 5))
        snap("21-library-list")
        app.terminate()
        app.launchArguments = ReaderUITestCase.keepLibrary // relaunch without reset: the layout choice must persist
        app.launch()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "On this iPhone")).firstMatch.waitForExistence(timeout: 10))
    }

    func testFilterAndSearchOnLargeLibrary() {
        launchLarge()
        XCTAssertTrue(comicCard("Series 1").waitForExistence(timeout: 60))
        snap("22-library-large")
        app.swipeUp(velocity: .fast)
        app.swipeUp(velocity: .fast)
        snap("23-library-large-scrolled")

        openLibraryFilter()
        XCTAssertTrue(app.buttons["Unread"].waitForExistence(timeout: 5))
        app.buttons["Unread"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(comicCard("Series 2").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "1 filter")).firstMatch.waitForExistence(timeout: 5))
        snap("24-library-filtered")

        let search = revealLibrarySearch()
        search.tap()
        search.typeText("Series 98")
        XCTAssertTrue(comicCard("Series 98").waitForExistence(timeout: 5))
        snap("25-library-large-search")
    }

    /// UX 16: closed, the header is "Library" and one ☰; open, it holds History, Updates, Search and Filter; × closes it.
    func testHeaderMenuOpensAndCloses() {
        launch(.seeded)
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 10))
        XCTAssertEqual(libraryMenuButton.label, "History, updates, search and filter")
        for name in ["History", "Updates", "Search", "Filter"] { XCTAssertFalse(app.buttons[name].exists, name) }
        snap("26-library-menu-closed")

        libraryMenuButton.tap()
        XCTAssertTrue(app.buttons["Filter"].waitForExistence(timeout: 5))
        for name in ["History", "Updates", "Search"] { XCTAssertTrue(app.buttons[name].exists, name) }
        XCTAssertEqual(libraryMenuButton.label, "Close menu")
        XCTAssertEqual(libraryMenuButton.value as? String, "Expanded")
        snap("27-library-menu-open")

        libraryMenuButton.tap()
        XCTAssertTrue(app.buttons["Filter"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(libraryMenuButton.label, "History, updates, search and filter")

        // Pushing a page from the menu closes it, so Library comes back to the single button.
        openHistory()
        closeUpdates()
        XCTAssertTrue(libraryMenuButton.waitForExistence(timeout: 5))
        XCTAssertEqual(libraryMenuButton.label, "History, updates, search and filter")
    }

    /// The Library stops fetching while a full-screen reader covers it, and catches up once the reader closes: the
    /// comic opened there is the one the Continue card offers.
    func testLibraryCatchesUpWhenTheReaderCloses() {
        launch(.seeded)
        let card = comicCard("Sample Manga")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["continue-card"].exists)
        card.tap()
        tapRead()
        XCTAssertTrue(page(1, of: 8).waitForExistence(timeout: 10))
        revealReaderChrome()
        XCTAssertTrue(app.buttons["Back to library"].waitForExistence(timeout: 5))
        app.buttons["Back to library"].tap()
        XCTAssertTrue(app.buttons["read-button"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        let resume = app.buttons["continue-card"]
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        XCTAssertEqual(resume.label, "Resume Sample Manga")
    }

    /// Categories only show as pills once the user has made one, and the pills carry no counts.
    func testCategoryPillsAppearWithACategory() {
        launch(.seeded)
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["All"].exists)

        tab("More").tap()
        app.buttons["Categories"].tap()
        let add = app.navigationBars.buttons["New category"] // the empty state has one too
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let field = app.textFields["Name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Shonen")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Shonen"].waitForExistence(timeout: 5))

        tab("Library").tap()
        XCTAssertTrue(app.buttons["All"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Shonen"].exists)
        XCTAssertTrue(app.buttons["All"].isSelected)
        snap("28-library-pills")
    }
}
