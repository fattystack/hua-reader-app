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
        let field = app.searchFields["Search all sources"]
        field.tap()
        field.typeText("fixture\n")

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
        app.buttons["Latest"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Another Series"].waitForExistence(timeout: 10))
        snap("52-browse-latest")
    }
}
