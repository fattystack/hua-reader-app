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
        XCTAssertTrue(app.staticTexts["Your sources"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Fixture Komga, komga.test"].exists)
        XCTAssertTrue(app.buttons["Fixture Library, opds.test"].exists)
        let field = app.searchFields["Search all sources"]
        field.tap()
        field.typeText("komga")
        XCTAssertTrue(app.buttons["Search all sources for \"komga\""].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Fixture Komga, komga.test"].exists)
        XCTAssertFalse(app.buttons["Fixture Library, opds.test"].exists)
        XCTAssertFalse(app.buttons["Import from Files and iCloud Drive"].exists)
        field.buttons["Clear text"].tap()

        field.typeText("fixture")
        app.buttons["Search all sources for \"fixture\""].tap()

        // One section per server, each with its own hits.
        XCTAssertTrue(app.staticTexts["Fixture Series"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Chapter One'")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Fixture Komga"].exists)
        XCTAssertTrue(app.staticTexts["Fixture Library"].exists)
        snap("51-browse-search-results")

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["2 chapters"].waitForExistence(timeout: 10))
    }

    func testLatestOpensRecentSeries() {
        launchFixtures()
        // Komga's Latest is in the row menu immediately; the row must not wait on a network check to lay it out.
        let komga = app.buttons["Fixture Komga, komga.test"]
        XCTAssertTrue(komga.waitForExistence(timeout: 2))
        komga.press(forDuration: 1.2)
        let latest = app.buttons["Latest"]
        XCTAssertTrue(latest.waitForExistence(timeout: 2))
        latest.tap()
        XCTAssertTrue(app.staticTexts["Another Series"].waitForExistence(timeout: 10))
        snap("52-browse-latest")
    }

    func testPinMovesTheSourceOutOfItsTypeSection() {
        launchFixtures()
        let komga = app.buttons["Fixture Komga, komga.test"]
        XCTAssertTrue(komga.waitForExistence(timeout: 10))
        komga.swipeRight()
        XCTAssertTrue(app.buttons["Pin"].waitForExistence(timeout: 5))
        app.buttons["Pin"].tap()
        let files = app.buttons["Import from Files and iCloud Drive"]
        XCTAssertTrue(files.waitForExistence(timeout: 5))
        XCTAssertLessThan(komga.frame.minY, files.frame.minY)
        XCTAssertTrue(app.staticTexts["Your sources"].exists)
    }

    func testOpeningASourceMovesItToRecent() {
        launchFixtures()
        let komga = app.buttons["Fixture Komga, komga.test"]
        let files = app.buttons["Import from Files and iCloud Drive"]
        XCTAssertTrue(komga.waitForExistence(timeout: 10))
        XCTAssertTrue(files.waitForExistence(timeout: 5))
        XCTAssertLessThan(files.frame.minY, komga.frame.minY)
        komga.tap()
        XCTAssertTrue(app.navigationBars["Fixture Komga"].waitForExistence(timeout: 10))
        app.navigationBars["Fixture Komga"].buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Your sources"].waitForExistence(timeout: 5))
        XCTAssertLessThan(komga.frame.minY, files.frame.minY)
    }
}
