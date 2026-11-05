import XCTest

@MainActor
final class BrowseSearchTests: ReaderUITestCase {
    private func launchFixtures() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        tab("Browse").tap()
    }

    func testSearchAllSourcesGroupsResultsByServer() {
        launchFixtures()
        snap("50-browse-sources")
        XCTAssertTrue(app.staticTexts["Manga sources"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["browse-tab-extensions"].exists)
        XCTAssertTrue(app.buttons["Fixture Komga, komga.test"].exists)
        XCTAssertTrue(app.buttons["Fixture Library, opds.test"].exists)
        let field = app.textFields["Search all sources"]
        field.tap()
        field.typeText("komga")
        XCTAssertTrue(app.buttons["Search all sources for \"komga\""].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Fixture Komga, komga.test"].exists)
        XCTAssertFalse(app.buttons["Fixture Library, opds.test"].exists)
        XCTAssertFalse(app.buttons["Import from Files and iCloud Drive"].exists)
        app.buttons["Clear text"].tap()

        field.typeText("fixture")
        app.buttons["Search all sources for \"fixture\""].tap()

        // One section per server, each with its own row of covers under a header that opens the server.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Chapter One'")).firstMatch.exists)
        XCTAssertTrue(app.buttons["Fixture Komga"].exists)
        XCTAssertTrue(app.buttons["Fixture Library"].exists)
        snap("51-browse-search-results")

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["2 chapters"].waitForExistence(timeout: 10))
    }

    func testLongPressOffersLatestPinAndSettings() {
        launchFixtures()
        // Komga's Latest is in the row menu immediately; the row must not wait on a network check to lay it out.
        let komga = app.buttons["Fixture Komga, komga.test"]
        XCTAssertTrue(komga.waitForExistence(timeout: 2))
        komga.press(forDuration: 1.2)
        let latest = app.buttons["Latest"]
        XCTAssertTrue(latest.waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["Pin"].exists)
        XCTAssertTrue(app.buttons["Source settings"].exists)
        snap("53-browse-row-menu")
        latest.tap()
        XCTAssertTrue(app.staticTexts["Another Series"].waitForExistence(timeout: 10))
        snap("52-browse-latest")
    }

    func testPinMovesTheSourceIntoPinned() {
        launchFixtures()
        let komga = app.buttons["Fixture Komga, komga.test"]
        let files = app.buttons["Import from Files and iCloud Drive"]
        XCTAssertTrue(komga.waitForExistence(timeout: 10))
        XCTAssertTrue(files.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Pinned"].exists)
        XCTAssertLessThan(files.frame.minY, komga.frame.minY)
        komga.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Pin"].waitForExistence(timeout: 5))
        app.buttons["Pin"].tap()
        XCTAssertTrue(app.staticTexts["Pinned"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Manga sources"].exists)
        XCTAssertLessThan(komga.frame.minY, files.frame.minY)

        komga.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Unpin"].waitForExistence(timeout: 5))
        app.buttons["Unpin"].tap()
        XCTAssertFalse(app.staticTexts["Pinned"].waitForExistence(timeout: 2))
    }

    func testSourceSettingsDeletesAServer() {
        launchFixtures()
        let komga = app.buttons["Fixture Komga, komga.test"]
        XCTAssertTrue(komga.waitForExistence(timeout: 10))
        komga.press(forDuration: 1.2)
        let settings = app.buttons["Source settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Fixture Komga"].waitForExistence(timeout: 5))
        // A LabeledContent row reads as one element, "Address, komga.test".
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'komga.test'")).firstMatch.exists)
        snap("54-browse-source-settings")
        app.buttons["source-remove"].tap()
        let confirm = app.sheets.firstMatch.buttons["Delete server"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Manga sources"].waitForExistence(timeout: 5))
        XCTAssertFalse(komga.waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["Fixture Library, opds.test"].exists)
    }
}
