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

    private func openExternalSeries(_ name: String = "Fixture Popular One", titleLanguages: String? = nil, ready: String = "summary-more") {
        app.launchArguments = ["-UITestReset", "-UITestExternalRepoFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (titleLanguages.map { ["-titleLanguages", $0] } ?? [])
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
        app.buttons[name].tap()
        XCTAssertTrue(app.buttons[ready].waitForExistence(timeout: 10))
    }

    private var summary: XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "When civil engineering student")).firstMatch
    }

    func testExternalSeriesAboutAndTitleLanguages() {
        openExternalSeries()
        let value = strip.value as? String ?? ""
        XCTAssertTrue(value.contains("Overgeared"), value)
        XCTAssertFalse(value.contains("템빨"), value)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Alternative Titles'")).count, 0)
        XCTAssertTrue(app.descendants(matching: .any)["Genres: Action, Adventure, Fantasy, Shounen, Game, Reincarnation, Virtual Reality"].exists)
        snap("01-external-series-about")

        // More opens nothing: the summary grows on the same page, and the strip is what opens the About page.
        app.buttons["summary-more"].tap()
        XCTAssertTrue(app.buttons["Less"].exists)
        XCTAssertFalse(app.navigationBars["About"].exists)
        strip.tap()
        XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 5))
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

    /// The Greatest Estate Developer as Asura Scans sends it: the stats line, the summary and a dash list of translated titles.
    func testDescriptionExpandsInPlaceAndTitlesAreFiltered() {
        openExternalSeries("The Greatest Estate Developer")
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        let label = summary.label
        for stray in ["Rank:", "Bookmarks", "- ", "Đại Số", "Pengembang"] { XCTAssertFalse(label.contains(stray), "\(stray) in the summary") }
        XCTAssertTrue(label.hasSuffix("build a better future?"))

        // English only, no dashes, and "+N" counts just the other titles in the reader's languages (ReaderCore tests the exact
        // number; the language recognizer can differ a little between macOS and the simulator, so only the shape is pinned here).
        let stripValue = strip.value as? String ?? ""
        XCTAssertTrue(stripValue.hasPrefix("The Greatest Estate Designer, Loco Frontera, and "), stripValue)
        XCTAssertTrue(stripValue.hasSuffix(" more"), stripValue)
        let others = Int(stripValue.dropFirst("The Greatest Estate Designer, Loco Frontera, and ".count).prefix { $0.isNumber }) ?? 0
        XCTAssertTrue((1...9).contains(others), stripValue)
        XCTAssertTrue(strip.staticTexts["The Greatest Estate Designer · Loco Frontera"].exists)
        XCTAssertTrue(strip.staticTexts["+\(others)"].exists)
        for stray in ["Đại Số", "Pengembang", "-"] { XCTAssertFalse(stripValue.contains(stray), stripValue) }
        snap("10-estate-collapsed")

        let collapsedHeight = summary.frame.height
        app.buttons["summary-more"].tap()
        XCTAssertTrue(app.buttons["Less"].waitForExistence(timeout: 2))
        XCTAssertGreaterThan(summary.frame.height, collapsedHeight + 20, "More shows the rest of the summary on the page")
        XCTAssertFalse(app.navigationBars["About"].exists)
        XCTAssertEqual(summary.label, label, "the expanded text is the same summary, with no translated titles")
        snap("11-estate-expanded")

        // The text itself folds it back too.
        summary.tap()
        XCTAssertTrue(app.buttons["More"].waitForExistence(timeout: 2))
        XCTAssertEqual(summary.frame.height, collapsedHeight, accuracy: 1)

        strip.tap()
        XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 5))
        for detail in ["Rank, #3", "Rating, 9.91", "Bookmarks, 117.8K"] {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", detail)).firstMatch.exists, detail)
        }
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "When civil engineering student")).firstMatch.exists)
        snap("12-estate-about-details")
        app.swipeUp()
        XCTAssertTrue(app.buttons["Show All 30 Titles"].exists)
        XCTAssertFalse(app.staticTexts["- The Greatest Estate Designer"].exists)
        snap("13-estate-about-titles")
    }

    /// With no title in the reader's languages the strip goes; the About page still lists every title.
    func testStripHidesWhenNoTitleIsInTheReadersLanguages() {
        openExternalSeries("The Greatest Estate Developer", titleLanguages: "hi")
        XCTAssertFalse(strip.exists)
        XCTAssertFalse(app.staticTexts["ALSO KNOWN AS"].exists)
        snap("14-estate-no-strip")
        app.descendants(matching: .any)["Genres: Manhwa, Action, Adventure, Comedy, Fantasy"].tap()
        XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 5))
        snap("15-estate-about-no-strip")
        app.swipeUp()
        XCTAssertTrue(app.buttons["Show All 30 Titles"].waitForExistence(timeout: 5), app.debugDescription)
    }

    private func assertDetails(_ details: [String]) {
        for detail in details {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", detail)).firstMatch.exists, detail)
        }
    }

    /// No genres, no titles and no summary, only a stats line: the section must still open the About page.
    func testSeriesWithOnlyStatsStillOpensAbout() {
        openExternalSeries("Fixture Popular Four", ready: "about-link")
        XCTAssertFalse(app.buttons["summary-more"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Rank'")).firstMatch.exists)
        XCTAssertEqual(app.buttons["about-link"].label, "Details")
        snap("16-stats-only-series")
        app.buttons["about-link"].tap()
        XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 5))
        assertDetails(["Rank, #3", "Rating, 9.91"])
        snap("17-stats-only-about")
    }

    /// An OPDS book never has genres: with a summary and a stats line the Details row opens the About page.
    func testOPDSBookWithoutGenresOpensAbout() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        tab("Browse").tap()
        app.buttons["Fixture Library, opds.test"].tap()
        app.buttons["All Comics"].tap()
        let book = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Chapter Two'")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 10))
        book.tap()
        XCTAssertTrue(app.staticTexts["A hero rises."].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Rank'")).firstMatch.exists)
        XCTAssertEqual(app.buttons["about-link"].label, "Details")
        snap("18-opds-book-details-link")
        app.buttons["about-link"].tap()
        XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 5))
        assertDetails(["Rank, #12", "Rating, 8.5"])
        snap("19-opds-book-about")
    }
}
