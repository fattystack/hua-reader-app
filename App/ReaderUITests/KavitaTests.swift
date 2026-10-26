import XCTest

@MainActor
final class KavitaTests: ReaderUITestCase {
    func testAddBrowseReadAndSyncProgress() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-UITestPro", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        // Add the server from the pasted OPDS address (the API key is part of it).
        tab("Browse").tap()
        app.buttons["Add Server"].tap()
        app.segmentedControls.buttons["Kavita"].tap()
        let address = app.textFields["OPDS URL"]
        address.tap()
        address.typeText("https://kavita.test/api/opds/fixturekey")
        app.textFields["Name"].tap()
        app.textFields["Name"].typeText("Fixture Kavita")
        snap("40-kavita-add")
        app.buttons["Add"].tap()

                XCTAssertTrue(app.buttons["Fixture Kavita, kavita.test"].waitForExistence(timeout: 5))
        app.buttons["Fixture Kavita, kavita.test"].tap()
        app.buttons["Fixture Series"].tap()
        let chapter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Chapter'")).firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout: 10))
        snap("41-kavita-chapter")
        chapter.tap()
        snap("42-kavita-details")

        // The server saved page 2: the reader opens there, and a page turn is posted back.
        app.buttons["Read"].tap()
        XCTAssertTrue(page(2, of: 3).waitForExistence(timeout: 15))
        snap("43-kavita-reader")
        page(2, of: 3).swipeLeft()
        XCTAssertTrue(page(3, of: 3).waitForExistence(timeout: 5))
        app.buttons["Close"].tap()

        // Reopening starts on the progress the fixture recorded.
        app.buttons["Read"].tap()
        XCTAssertTrue(page(3, of: 3).waitForExistence(timeout: 15))

        // Opening and closing without turning a page must not post progress (the fixture resets on a repeat save).
        app.buttons["Close"].tap()
        app.buttons["Read"].tap()
        XCTAssertTrue(page(3, of: 3).waitForExistence(timeout: 15))
    }
}
