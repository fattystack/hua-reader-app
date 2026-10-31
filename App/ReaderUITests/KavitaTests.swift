import XCTest

@MainActor
final class KavitaTests: ReaderUITestCase {
    func testAddBrowseReadAndSyncProgress() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-UITestPro", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        // Add the server from the pasted OPDS address (the API key is part of it).
        tab("Browse").tap()
        app.buttons["Add server"].tap()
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
        revealReaderChrome()
        app.buttons["Close"].tap()

        // Reopening starts on the progress the fixture recorded.
        app.buttons["Read"].tap()
        XCTAssertTrue(page(3, of: 3).waitForExistence(timeout: 15))

        // Opening and closing without turning a page must not post progress (the fixture resets on a repeat save).
        revealReaderChrome()
        app.buttons["Close"].tap()
        app.buttons["Read"].tap()
        XCTAssertTrue(page(3, of: 3).waitForExistence(timeout: 15))
    }

    func testMissingKeyRowStaysVisibleAndDeletable() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-UITestPro", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        tab("Browse").tap()
        app.buttons["Add server"].tap()
        app.segmentedControls.buttons["Kavita"].tap()
        app.textFields["OPDS URL"].tap()
        app.textFields["OPDS URL"].typeText("https://kavita.test/api/opds/fixturekey")
        app.textFields["Name"].tap()
        app.textFields["Name"].typeText("Fixture Kavita")
        app.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["Fixture Kavita, kavita.test"].waitForExistence(timeout: 5))

        // Relaunch without a reset or the fixture (which reseeds servers), with the key gone: the row stays, says why, and Source settings deletes it.
        app.terminate()
        app.launchArguments = ["-UITestPro", "-UITestDropKavitaKey", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        tab("Browse").tap()
        // Servers from earlier tests persist, so the row may be below the fold.
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Key missing"))
        let row = rows.firstMatch
        _ = row.waitForExistence(timeout: 5)
        for _ in 0..<4 where !row.exists || !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable)
        // Browse rows no longer swipe: Delete lives in Source settings, reached from the long-press menu.
        row.press(forDuration: 1.2)
        let settings = app.buttons["Source settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let remove = app.buttons["source-remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        let confirm = app.sheets.firstMatch.buttons["Delete server"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    }
}
