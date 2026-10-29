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
        app.buttons["Filter"].tap()
        XCTAssertTrue(app.buttons["Display"].waitForExistence(timeout: 5))
        app.buttons["Display"].tap()
        XCTAssertTrue(app.buttons["List"].waitForExistence(timeout: 5))
        app.buttons["List"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "On this iPhone")).firstMatch.waitForExistence(timeout: 5))
        snap("21-library-list")
        app.terminate()
        app.launchArguments = [] // relaunch without reset: the layout choice must persist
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

        app.buttons["Filter"].tap()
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
}
