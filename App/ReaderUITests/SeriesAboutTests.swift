import XCTest

/// The description and genres on a series page: folded and unfolded in place, the alternative titles inside it, the genre
/// chips, Settings > Title languages, and the searches a hold on a title or a genre starts.
@MainActor
final class SeriesAboutTests: ReaderUITestCase {
    /// The folded description. Its label is the whole text, however much of it is on screen.
    private var descriptionText: XCUIElement { app.descendants(matching: .any).matching(identifier: "series-description").firstMatch }
    /// The chevron under the description: "Show more" folded, "Show less" unfolded.
    private var toggle: XCUIElement { app.buttons["description-toggle"] }
    private var summary: XCUIElement { app.staticTexts.matching(identifier: "series-summary").firstMatch }
    private var showAllTitles: XCUIElement { app.buttons["show-all-titles"] }

    private func startKomga() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        tab("Browse").tap()
        app.buttons["Fixture Komga, komga.test"].tap()
        app.buttons["Fixture Manga"].tap()
    }

    private func openExternalSeries(_ name: String = "Fixture Popular One", titleLanguages: String? = nil, ready: String = "description-toggle") {
        app.launchArguments = ["-UITestReset", "-UITestExternalRepoFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (titleLanguages.map { ["-titleLanguages", $0] } ?? [])
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        openExtensions()
        app.buttons["Add repository"].tap()
        app.alerts.firstMatch.buttons["I understand"].tap()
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

        openBrowseTab("sources")
        app.buttons["external-source-fixture.a"].tap()
        app.buttons[name].tap()
        XCTAssertTrue(app.descendants(matching: .any)[ready].waitForExistence(timeout: 10))
    }

    /// Swipes up until `element` can be tapped.
    private func reveal(_ element: XCUIElement) {
        for _ in 0..<5 where !element.isHittable { app.swipeUp() }
    }

    func testDescriptionUnfoldsInPlaceWithTitlesAndGenres() {
        openExternalSeries()
        let folded = descriptionText.label
        XCTAssertTrue(folded.hasPrefix("A made-up series for tests."), folded)
        XCTAssertTrue(folded.contains("Alternative titles:"), folded)
        XCTAssertTrue(folded.contains("- Overgeared"), folded)
        XCTAssertFalse(folded.contains("템빨"), "only titles in the reader's languages: \(folded)")
        XCTAssertEqual(toggle.label, "Show more")
        XCTAssertTrue(app.descendants(matching: .any)["Genres: Action, Adventure, Fantasy, Shounen, Game, Reincarnation, Virtual Reality"].exists)
        XCTAssertTrue(app.buttons["Virtual Reality"].exists, "every genre is a chip")
        XCTAssertLessThan(descriptionText.frame.height, 80, "three lines while folded")
        snap("01-external-series-description-folded")

        // The description grows on the page; there is no About page any more.
        toggle.tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 2))
        XCTAssertEqual(toggle.label, "Show less")
        XCTAssertFalse(app.navigationBars["About"].exists)
        XCTAssertTrue(summary.label.hasSuffix("The truth behind the forge waits at the end."), summary.label)
        XCTAssertTrue(app.staticTexts["Alternative titles:"].exists)
        XCTAssertTrue(app.buttons["Overgeared"].exists)
        XCTAssertFalse(app.buttons["템빨"].exists)
        reveal(showAllTitles)
        XCTAssertEqual(showAllTitles.label, "Show all 6 titles")
        snap("02-external-series-description-unfolded")

        showAllTitles.tap()
        XCTAssertTrue(app.buttons["템빨"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["Во всеоружии"].exists)
        XCTAssertFalse(showAllTitles.exists)
        snap("03-external-series-all-titles")

        // The text itself folds it back.
        for _ in 0..<5 where !summary.isHittable { app.swipeDown() }
        summary.tap()
        XCTAssertTrue(descriptionText.waitForExistence(timeout: 2))
        XCTAssertEqual(toggle.label, "Show more")
    }

    func testTitleLanguagesSettingDecidesWhichTitlesAreListed() {
        openExternalSeries()
        toggle.tap()
        XCTAssertTrue(app.buttons["Overgeared"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["템빨"].exists)

        // Korean on in Settings, then the unfolded description lists 템빨 too.
        tab("More").tap()
        app.buttons["Advanced"].tap()
        let row = app.staticTexts["Title languages"]
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        row.tap()
        let korean = app.buttons["Korean"]
        XCTAssertTrue(korean.waitForExistence(timeout: 5))
        korean.tap()
        snap("05-settings-title-languages")
        tab("Browse").tap()
        XCTAssertTrue(app.buttons["템빨"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["テムパル"].exists)
        snap("06-external-series-after-adding-korean")
    }

    func testKomgaSeriesDescription() {
        startKomga()
        let series = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()
        XCTAssertTrue(descriptionText.waitForExistence(timeout: 10))
        XCTAssertTrue(descriptionText.label.contains("- Overgeared"), descriptionText.label)
        XCTAssertTrue(app.staticTexts["Ongoing · Fixture Komga"].exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Genres: Fantasy'")).firstMatch.exists)
        snap("07-komga-series-description")
    }

    /// A Library row carries no metadata, so the page must fetch it: the titles show and search by alternative title works.
    func testSavedKomgaSeriesKeepsTitlesWhenReopenedFromLibrary() {
        startKomga()
        let series = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()
        XCTAssertTrue(descriptionText.waitForExistence(timeout: 10))
        app.buttons["Add to Library"].tap()
        XCTAssertTrue(app.buttons["In Library"].waitForExistence(timeout: 5))

        tab("Library").tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(descriptionText.waitForExistence(timeout: 10))
        XCTAssertTrue(descriptionText.label.contains("- Overgeared"), descriptionText.label)
        XCTAssertTrue(app.staticTexts["Ongoing · Fixture Komga"].exists)
        snap("09-komga-series-from-library")

        app.navigationBars.buttons.firstMatch.tap()
        let search = revealLibrarySearch()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("템빨")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
    }

    func testSeriesWithoutMetadataShowsNoDescription() {
        startKomga()
        let series = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Another Series'")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()
        XCTAssertTrue(app.staticTexts["1 chapter"].waitForExistence(timeout: 10))
        XCTAssertFalse(descriptionText.exists)
        XCTAssertFalse(toggle.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Genres:'")).firstMatch.exists)
        snap("08-empty-metadata-series")
    }

    /// Something on the page (the header, combined for VoiceOver) whose label contains `text`.
    private func labelled(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// The Greatest Estate Developer as Asura Scans sends it: the stats line, the summary and a dash list of translated titles.
    /// The stats go to the header (the rating as stars out of 5); the description is the summary and the titles.
    func testHeaderShowsStatsAndDescriptionListsFilteredTitles() {
        openExternalSeries("The Greatest Estate Developer")
        XCTAssertTrue(labelled("out of 5").exists)
        XCTAssertTrue(labelled("Ranked #3").exists)
        XCTAssertTrue(labelled("117.8K bookmarks").exists)
        let folded = descriptionText.label
        XCTAssertTrue(folded.hasPrefix("When civil engineering student"), "the summary comes first: \(folded)")
        // Then the titles, as the folded text reads them.
        let parts = ["build a better future?", "Alternative titles:", "- The Greatest Estate Designer"]
        let places = parts.map { folded.range(of: $0)?.lowerBound }
        XCTAssertFalse(places.contains(nil), folded)
        XCTAssertEqual(places.compactMap { $0 }, places.compactMap { $0 }.sorted(), folded)
        for stray in ["Đại Số", "Pengembang", "•", "Rank:", "Rating:", "Bookmarks:"] {
            XCTAssertFalse(folded.contains(stray), "\(stray) in \(folded)")
        }
        snap("10-estate-folded")

        toggle.tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 2))
        XCTAssertTrue(summary.label.hasPrefix("When civil engineering student"), summary.label)
        XCTAssertTrue(summary.label.hasSuffix("build a better future?"), summary.label)
        for stat in ["Rank: #3", "Rating: 9.91", "Bookmarks: 117.8K"] { XCTAssertFalse(app.staticTexts[stat].exists, stat) }
        XCTAssertTrue(app.buttons["The Greatest Estate Designer"].exists)
        XCTAssertFalse(app.buttons["Đại Số Lượng Lãnh Địa Thiết Kế Sư"].exists)
        snap("11-estate-unfolded")

        reveal(showAllTitles)
        XCTAssertEqual(showAllTitles.label, "Show all 30 titles")
        showAllTitles.tap()
        XCTAssertTrue(app.buttons["Đại Số Lượng Lãnh Địa Thiết Kế Sư"].waitForExistence(timeout: 2))
        snap("12-estate-all-titles")
    }

    /// With no title in the reader's languages none is listed until Show all is tapped.
    func testNoTitleInTheReadersLanguagesLeavesShowAll() {
        openExternalSeries("The Greatest Estate Developer", titleLanguages: "hi")
        XCTAssertFalse(descriptionText.label.contains("- "), descriptionText.label)
        toggle.tap()
        XCTAssertTrue(app.staticTexts["Alternative titles:"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["The Greatest Estate Designer"].exists)
        reveal(showAllTitles)
        XCTAssertEqual(showAllTitles.label, "Show all 30 titles")
        snap("14-estate-no-title-in-languages")
        showAllTitles.tap()
        XCTAssertTrue(app.buttons["The Greatest Estate Designer"].waitForExistence(timeout: 2))
    }

    /// No genres, no titles and no summary, only a stats line: the header shows the stats, and there is no description.
    func testSeriesWithOnlyStatsShowsThemInTheHeader() {
        openExternalSeries("Fixture Popular Four", ready: "series-title")
        XCTAssertTrue(labelled("Ranked #3").waitForExistence(timeout: 2))
        XCTAssertTrue(labelled("out of 5").exists)
        XCTAssertFalse(descriptionText.exists)
        XCTAssertFalse(toggle.exists)
        snap("16-stats-only-series")
    }

    /// An OPDS book has a description and stats but never genres. The stats go to the header, leaving one line of summary
    /// with nothing to unfold.
    func testOPDSBookDescription() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        tab("Browse").tap()
        app.buttons["Fixture Library, opds.test"].tap()
        app.buttons["All Comics"].tap()
        let book = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Chapter Two'")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 10))
        book.tap()
        XCTAssertTrue(descriptionText.waitForExistence(timeout: 10))
        XCTAssertEqual(descriptionText.label, "A hero rises.")
        XCTAssertTrue(labelled("Ranked #12").exists)
        XCTAssertTrue(labelled("out of 5").exists)
        XCTAssertFalse(toggle.exists)
        snap("18-opds-book-description")
    }

    /// Holding a genre opens the series' source searching for it.
    func testHoldingAGenreSearchesTheSource() {
        openExternalSeries()
        let chip = app.buttons["Fantasy"]
        XCTAssertTrue(chip.exists)
        chip.press(forDuration: 0.8)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Fantasy")
        XCTAssertTrue(app.buttons["The Greatest Estate Developer"].waitForExistence(timeout: 10))
        snap("20-genre-search")
    }

    /// Holding the title opens Global search for it; a result opens its series page on the same stack.
    func testHoldingTheTitleSearchesEverySource() {
        openExternalSeries()
        let title = app.descendants(matching: .any).matching(identifier: "series-title").firstMatch
        XCTAssertTrue(title.exists)
        title.press(forDuration: 0.8)
        XCTAssertTrue(app.navigationBars["Global search"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.searchFields.firstMatch.value as? String, "Fixture Popular One")
        let hit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Popular One'")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 10))
        snap("21-global-search")
        hit.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
    }

    /// Holding an alternative title searches every source for that title.
    func testHoldingAnAlternativeTitleSearchesEverySource() {
        openExternalSeries()
        toggle.tap()
        let title = app.buttons["Overgeared"]
        XCTAssertTrue(title.waitForExistence(timeout: 2))
        title.press(forDuration: 0.8)
        XCTAssertTrue(app.navigationBars["Global search"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.searchFields.firstMatch.value as? String, "Overgeared")
    }
}
