import XCTest

/// The About section on a series page, its About and All Titles pages, and Settings > Title Languages.
@MainActor
final class SeriesAboutTests: ReaderUITestCase {
    private var strip: XCUIElement { app.buttons["Also known as"] }

    private func startKomga() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        tab("Browse").tap()
        app.buttons["Fixture Komga, komga.test"].tap()
        app.buttons["Fixture Manga"].tap()
    }

    private func openExternalSeries() {
        app.launchArguments = ["-UITestReset", "-UITestExternalRepoFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        tab("More").tap()
        app.buttons["External Sources"].tap()
        app.buttons["Add Repository"].tap()
        app.alerts.firstMatch.buttons["I Understand"].tap()
        let field = app.textFields["repoLinkField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("https://external.test/repo/repo.json\n")
        XCTAssertTrue(app.staticTexts["Name, Fixture Repo"].waitForExistence(timeout: 10))
        app.buttons["confirmRepo"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Fixture Repo")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        app.buttons["install-fixture.a"].tap()
        XCTAssertTrue(app.staticTexts["Installed · 1.4.12"].waitForExistence(timeout: 10))

        tab("Browse").tap()
        app.buttons["external-source-fixture.a"].tap()
        app.buttons["Fixture Popular One"].tap()
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
    }

    func testExternalSeriesAboutAndTitleLanguages() {
        openExternalSeries()
        let value = strip.value as? String ?? ""
        XCTAssertTrue(value.contains("Overgeared"), value)
        XCTAssertFalse(value.contains("템빨"), value)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Alternative Titles'")).count, 0)
        XCTAssertTrue(app.descendants(matching: .any)["Genres: Action, Adventure, Fantasy, Shounen, Game, Reincarnation, Virtual Reality"].exists)
        snap("01-external-series-about")

        app.buttons["summary-more"].tap()
        // Classic List headers are uppercased, so match either spelling.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Description")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Fixture Author")).firstMatch.exists)
        snap("02-about-page")

        app.swipeUp()
        app.buttons["Show All 6 Titles"].tap()
        let all = app.buttons["All 6"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        XCTAssertTrue(app.staticTexts["Korean"].waitForExistence(timeout: 5))
        snap("03-all-titles")
        app.buttons["My Languages"].tap()
        XCTAssertFalse(app.staticTexts["Korean"].waitForExistence(timeout: 1))
        snap("04-all-titles-mine")

        // Korean on in Settings, then the strip on the series page shows 템빨.
        tab("More").tap()
        // More still has External Sources open from setup.
        for _ in 0..<3 where !app.staticTexts["Settings"].exists { app.navigationBars.buttons.firstMatch.tap() }
        app.staticTexts["Settings"].tap()
        let row = app.staticTexts["Title Languages"]
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        row.tap()
        let korean = app.buttons["Korean"]
        XCTAssertTrue(korean.waitForExistence(timeout: 5))
        korean.tap()
        snap("05-settings-title-languages")
        tab("Browse").tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        XCTAssertTrue((strip.value as? String ?? "").contains("템빨"), strip.debugDescription)
        snap("06-external-series-after-adding-korean")
    }

    func testKomgaSeriesAbout() {
        startKomga()
        let series = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        XCTAssertTrue((strip.value as? String ?? "").contains("Overgeared"))
        XCTAssertTrue(app.staticTexts["Ongoing · Fixture Komga"].exists)
        snap("07-komga-series-about")
    }

    /// A Library row carries no metadata, so the page must fetch it: the strip shows and search by alternative title works.
    func testSavedKomgaSeriesKeepsTitlesWhenReopenedFromLibrary() {
        startKomga()
        let series = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        app.buttons["Add to Library"].tap()
        XCTAssertTrue(app.buttons["In Library"].waitForExistence(timeout: 5))

        tab("Library").tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        XCTAssertTrue((strip.value as? String ?? "").contains("Overgeared"))
        XCTAssertTrue(app.staticTexts["Ongoing · Fixture Komga"].exists)
        snap("09-komga-series-from-library")

        app.navigationBars.buttons.firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("템빨")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
    }

    func testSeriesWithoutMetadataShowsNoAbout() {
        startKomga()
        let series = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Another Series'")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()
        XCTAssertTrue(app.staticTexts["1 Chapter"].waitForExistence(timeout: 10))
        XCTAssertFalse(strip.exists)
        XCTAssertFalse(app.staticTexts["ALSO KNOWN AS"].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Genres:'")).firstMatch.exists)
        snap("08-empty-metadata-series")
    }
}
