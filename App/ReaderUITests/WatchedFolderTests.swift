import XCTest

/// `-UITestWatchedFolder` points the watched folder at a temp dir holding one PDF, since UI tests can't drive the system picker.
final class WatchedFolderTests: ReaderUITestCase {
    func testWatchedFolderImportsNewFile() {
        app.launchArguments = [Library.empty.rawValue, "-UITestWatchedFolder", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        XCTAssertTrue(comicCard("Dropped In Folder").waitForExistence(timeout: 30))
        snap("40-watched-library")

        tab("More").tap()
        app.staticTexts["Settings"].tap()
        app.swipeUp() // the Reader Pro row pushes Watched Folder below the fold
        XCTAssertTrue(app.staticTexts["Watched Folder"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Watched Comics"].exists)
        snap("41-watched-settings")
    }
}
