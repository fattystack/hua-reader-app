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
        app.buttons["Advanced"].tap()
        XCTAssertTrue(app.staticTexts["Watched folder"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Watched folder, Watched Comics"].exists)
        snap("41-watched-settings")
    }
}
