import XCTest

@MainActor
final class BookmarkTests: ReaderUITestCase {
    private func openSampleChrome() {
        let card = comicCard("Ashen Tide") // a one-file group is titled by its seriesName
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        tapRead()
        let first = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Page '")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    func testBookmarkSurvivesRelaunchAndSubtitleShows() {
        app.launchArguments = ["-UITestSeedLibrary", "-UITestSeries", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        openSampleChrome()
        XCTAssertTrue(app.staticTexts["Ashen Tide"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sample Manga"].exists)
        app.buttons["Reader settings"].tap()
        app.buttons["All reader settings"].tap()
        app.buttons["Add bookmark"].tap()
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5))
        snap("40-reader-bookmarked")

        app.terminate()
        app.launchArguments = [] // relaunch without reset
        app.launch()
        openSampleChrome()
        app.buttons["Reader settings"].tap()
        app.buttons["All reader settings"].tap()
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Page 1"].waitForExistence(timeout: 5))
        snap("41-reader-bookmarks-list")
    }
}
