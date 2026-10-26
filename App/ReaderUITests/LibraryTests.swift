import XCTest

@MainActor
final class LibraryTests: ReaderUITestCase {
    private func launchLarge() {
        app.launchArguments = ["-UITestSeedLarge", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
    }

    private func choose(_ menu: String, _ item: String) {
        app.buttons[menu].tap()
        app.buttons[item].firstMatch.tap()
    }

    func testGridAndListToggle() {
        launch(.seeded)
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 10))
        snap("20-library-grid")
        choose("Sort and categories", "List")
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 5))
        snap("21-library-list")
        app.terminate()
        app.launchArguments = [] // relaunch without reset: the layout choice must persist
        app.launch()
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 10))
    }

    func testFilterAndSearchOnLargeLibrary() {
        launchLarge()
        XCTAssertTrue(comicCard("Series 1").waitForExistence(timeout: 60))
        snap("22-library-large")
        app.swipeUp(velocity: .fast)
        app.swipeUp(velocity: .fast)
        snap("23-library-large-scrolled")

        choose("Filter", "ZIP")
        XCTAssertTrue(comicCard("Series 2").waitForExistence(timeout: 10))
        app.buttons["Filter"].tap()
        app.buttons["Unread only"].tap()
        snap("24-library-filtered")

        for _ in 0..<4 { app.swipeDown(velocity: .fast) } // back to the top, where the search field is
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("Series 98")
        XCTAssertTrue(comicCard("Series 98").waitForExistence(timeout: 5))
        snap("25-library-large-search")
    }
}
