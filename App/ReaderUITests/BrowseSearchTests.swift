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
        XCTAssertTrue(app.staticTexts["Komga"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["OPDS"].exists)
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
        XCTAssertTrue(app.staticTexts["2 Chapters"].waitForExistence(timeout: 10))
    }

    func testLatestOpensRecentSeries() {
        launchFixtures()
        // Komga's Latest is in the row immediately; the row must not wait on a network check to lay it out.
        let latest = app.buttons["Latest"].firstMatch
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
        XCTAssertTrue(app.staticTexts["Pinned"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Komga"].exists)
    }

    func testOpeningASourceMovesItToRecent() {
        launchFixtures()
        app.buttons["Fixture Komga, komga.test"].tap()
        XCTAssertTrue(app.navigationBars["Fixture Komga"].waitForExistence(timeout: 10))
        app.navigationBars["Fixture Komga"].buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Recent"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Komga"].exists)
        XCTAssertTrue(app.staticTexts["OPDS"].exists)
    }
}
