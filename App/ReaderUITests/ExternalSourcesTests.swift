import XCTest

@MainActor
final class ExternalSourcesTests: ReaderUITestCase {
    /// Rows merge their pieces into one label, so match on a part of it.
    private func text(_ part: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    func testAddOpenAndRemoveRepository() {
        app.launchArguments = ["-UITestReset", "-UITestExternalRepoFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        openExtensions()
        XCTAssertTrue(app.staticTexts["No repositories added"].waitForExistence(timeout: 5))
        snap("90-external-empty")

        app.buttons["Add repository"].tap()
        let notice = app.alerts.firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertTrue(notice.staticTexts["External sources are made by third parties. You are responsible for what you add and read."].exists)
        notice.buttons["I understand"].tap()
        let field = app.textFields["repoLinkField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["confirmRepo"].isEnabled)
        field.typeText("https://external.test/repo/repo.json\n")
        XCTAssertTrue(text("Name, Fixture Repo").waitForExistence(timeout: 10))
        XCTAssertTrue(text("3 sources · 2 languages").exists)
        snap("91-external-add")
        app.buttons["confirmRepo"].tap()

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Fixture Repo")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.hasSuffix("2 sources"), "18+ source not counted by default: \(row.label)")
        snap("92-external-list")

        row.tap()
        XCTAssertTrue(text("Sample Source A").waitForExistence(timeout: 10))
        XCTAssertTrue(text("Sample Source B").exists)
        XCTAssertFalse(text("Sample Source C").exists, "18+ source hidden by default")
        snap("93-external-repo")
        let filter = app.searchFields.firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        filter.tap()
        filter.typeText("source b")
        XCTAssertTrue(text("Sample Source B").waitForExistence(timeout: 5))
        XCTAssertFalse(text("Sample Source A").exists, "filtered out by name")
        filter.buttons["Clear text"].tap()
        XCTAssertTrue(text("Sample Source A").waitForExistence(timeout: 5))
        // An active search shows Close in place of the back button.
        app.navigationBars.buttons["Close"].tap()
        app.navigationBars.buttons.firstMatch.tap()

        row.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["No repositories added"].waitForExistence(timeout: 5))
    }

    /// Adds the fixture repository and opens it.
    private func openFixtureRepo(_ extra: [String] = []) {
        app.launchArguments = ["-UITestReset", "-UITestExternalRepoFixture"] + extra + ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        openExtensions()
        app.buttons["Add repository"].tap()
        app.alerts.firstMatch.buttons["I understand"].tap()
        let field = app.textFields["repoLinkField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("https://external.test/repo/repo.json\n")
        XCTAssertTrue(text("Name, Fixture Repo").waitForExistence(timeout: 10))
        app.buttons["confirmRepo"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Fixture Repo")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(text("Sample Source A").waitForExistence(timeout: 10))
    }

    /// The second fixture repository: short language tags (EN, JP, KR, Multi…) and the red 18+ tags.
    private func openLanguageRepo(showAdult: Bool) {
        let adult = showAdult ? ["-externalSourcesShowAdult", "YES"] : []
        app.launchArguments = ["-UITestReset", "-UITestExternalRepoFixture"] + adult + ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        openExtensions()
        app.buttons["Add repository"].tap()
        app.alerts.firstMatch.buttons["I understand"].tap()
        let field = app.textFields["repoLinkField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("https://external.test/repo2/repo.json\n")
        XCTAssertTrue(text("Name, Language Fixture").waitForExistence(timeout: 10))
        app.buttons["confirmRepo"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Language Fixture")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(text("Sample English").waitForExistence(timeout: 10))
    }

    func testLanguageTagsAndAdultTags() {
        openLanguageRepo(showAdult: false)
        for code in ["All", "EN", "JP", "KR", "Multi"] {
            XCTAssertFalse(app.buttons[code].exists, "no \(code) language chip")
        }
        XCTAssertTrue(text("Some 18+ · JP").exists, "mixed source tagged, Japanese as JP")
        XCTAssertTrue(text("Multi · 1.4.12").exists, "English and Spanish source tagged Multi")
        XCTAssertTrue(text("KR · 1.4.12").exists)
        XCTAssertTrue(text("AR · 1.4.12").exists, "other languages keep their code")
        XCTAssertFalse(text("Sample Adult").exists, "adult source hidden while 18+ is off")
        snap("93b-external-languages")

        app.terminate()
        openLanguageRepo(showAdult: true)
        XCTAssertTrue(text("Sample Adult").waitForExistence(timeout: 5))
        XCTAssertTrue(text("18+ · EN").exists, "adult source tagged")
        snap("93e-external-adult-shown")
    }

    func testInstallAndUninstall() {
        openFixtureRepo()
        app.buttons["install-fixture.a"].tap()
        XCTAssertTrue(text("Installed · 1.4.12").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["install-fixture.a"].exists)
        snap("94-external-installed")

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Installed webtoon / manga extensions"].waitForExistence(timeout: 5))
        snap("95-external-installed-list")
        let installed = app.staticTexts["Sample Source A"].firstMatch
        installed.swipeLeft()
        app.buttons["Uninstall"].tap()
        XCTAssertFalse(app.staticTexts["Installed webtoon / manga extensions"].waitForExistence(timeout: 2))
    }

    /// A source's search runs as the reader types, without Return.
    func testSourceSearchRunsWhileTyping() {
        openFixtureRepo()
        app.buttons["install-fixture.a"].tap()
        XCTAssertTrue(text("Installed · 1.4.12").waitForExistence(timeout: 10))
        openBrowseTab("sources")
        let row = app.buttons["external-source-fixture.a"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let one = app.buttons["Fixture Popular One"]
        XCTAssertTrue(one.waitForExistence(timeout: 10))

        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("Tw")
        XCTAssertTrue(app.buttons["Fixture Popular Two"].waitForExistence(timeout: 10))
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: one)
        waitForExpectations(timeout: 10)
    }

    func testMismatchedKeyIsRefused() {
        openFixtureRepo()
        app.buttons["install-fixture.b"].tap()
        let alert = app.alerts["Couldn’t install"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        XCTAssertTrue(alert.staticTexts["This source’s signing key doesn’t match the repository."].exists, alert.debugDescription)
        snap("96-external-key-mismatch")
        alert.buttons["OK"].tap()
        XCTAssertTrue(app.buttons["install-fixture.b"].exists, "still not installed")
    }

    /// Installs the fixture source, then browses it: the External section, the Popular grid, search inside the source
    /// and "Search all sources". The fixture adapter answers; no real package runs.
    func testBrowseInstalledSource() {
        openFixtureRepo()
        app.buttons["install-fixture.a"].tap()
        XCTAssertTrue(text("Installed · 1.4.12").waitForExistence(timeout: 10))

        openBrowseTab("sources")
        XCTAssertTrue(app.staticTexts["Manga sources"].waitForExistence(timeout: 5))
        let row = app.buttons["external-source-fixture.a"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        snap("97-external-browse")
        let names = app.textFields["Search all sources"]
        names.tap()
        names.typeText("nothing like it")
        XCTAssertTrue(app.buttons["Search all sources for \"nothing like it\""].waitForExistence(timeout: 5))
        XCTAssertFalse(row.waitForExistence(timeout: 2), "typing filters installed sources by name")
        app.buttons["Clear text"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))

        row.tap()
        let one = app.buttons["Fixture Popular One"]
        XCTAssertTrue(one.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Fixture Popular Five"].exists)
        snap("98-external-source")
        // mihon's chips under the search bar; the source picker and Open in browser sit in the ⋯ menu.
        XCTAssertTrue(app.buttons["Latest"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["external-more"].exists)

        // The source's own filters: the Filter chip opens them, and the Romance genre narrows the list.
        let filter = app.buttons["external-filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        filter.tap()
        XCTAssertTrue(app.buttons["Sort By"].waitForExistence(timeout: 5))
        let status = app.buttons["Status"]
        XCTAssertTrue(status.exists)
        XCTAssertEqual(status.value as? String, "All")
        // A Select opens in place as Genres does, its options rows under it rather than a system menu.
        status.tap()
        let completed = app.buttons["Completed"]
        XCTAssertTrue(completed.waitForExistence(timeout: 5))
        completed.tap()
        XCTAssertEqual(status.value as? String, "Completed")
        XCTAssertTrue(completed.isSelected)
        app.buttons["All"].tap()
        XCTAssertEqual(status.value as? String, "All")
        status.tap()
        app.buttons["Genres"].tap()
        let romance = app.buttons["Romance"]
        XCTAssertTrue(romance.waitForExistence(timeout: 5))
        romance.tap()
        snap("98b-external-filters")
        app.buttons["source-filter-apply"].tap()
        XCTAssertTrue(app.buttons["Fixture Popular Two"].waitForExistence(timeout: 10))
        XCTAssertFalse(one.waitForExistence(timeout: 2))
        // Popular puts the filters back to the source's defaults.
        app.buttons["Popular"].tap()
        XCTAssertTrue(one.waitForExistence(timeout: 10))

        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("Two\n")
        XCTAssertTrue(app.buttons["Fixture Popular Two"].waitForExistence(timeout: 10))
        XCTAssertFalse(one.exists)

        app.buttons["Fixture Popular Two"].tap()
        XCTAssertTrue(app.staticTexts["Fixture Author"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Fixture Popular Two"].waitForExistence(timeout: 5))
        // The search is still active on the source page, and an active search shows Close in place of the back button.
        let close = app.navigationBars.buttons["Close"]
        if close.waitForExistence(timeout: 2) { close.tap() }
        app.navigationBars.buttons.firstMatch.tap()

        let all = app.textFields["Search all sources"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        all.tap()
        all.typeText("Three\n")
        XCTAssertTrue(app.buttons["Fixture Popular Three"].waitForExistence(timeout: 10))
        snap("99-external-search")
    }

    /// A chapter row streams the chapter into the reader; its download button fetches the pages into the library.
    func testReadAndDownloadExternalChapter() {
        openFixtureRepo()
        app.buttons["install-fixture.a"].tap()
        XCTAssertTrue(text("Installed · 1.4.12").waitForExistence(timeout: 10))

        openBrowseTab("sources")
        app.buttons["external-source-fixture.a"].tap()
        app.buttons["Fixture Popular One"].tap()
        XCTAssertTrue(app.staticTexts["Fixture Author"].waitForExistence(timeout: 10))

        let chapter = app.buttons["Chapter 1"]
        XCTAssertTrue(chapter.waitForExistence(timeout: 10))
        snap("100-external-series")
        chapter.tap()
        XCTAssertTrue(page(1, of: 3).waitForExistence(timeout: 15))
        snap("101-external-reader")
        revealReaderChrome()
        app.buttons["Close"].tap()

        // The reading mode is picked in the reader and remembered for the series.
        // Opened once, the row's label gains the page it was left on, so `chapter` no longer finds it.
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter 1,'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let first = page(1, of: 3)
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        let settings = app.buttons["Reader settings"]
        XCTAssertFalse(settings.exists, "controls start hidden")
        revealReaderChrome()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let webtoon = app.buttons["Webtoon"]
        XCTAssertTrue(webtoon.waitForExistence(timeout: 5))
        // The fixture series is tagged Shounen, so the automatic mode is right to left, and the sheet says why.
        XCTAssertTrue(app.buttons["Right to left"].isSelected)
        let note = app.staticTexts["reader-auto-mode-note"]
        XCTAssertTrue(note.exists)
        XCTAssertEqual(note.label, "Picked automatically: the series is tagged Shounen.")
        webtoon.tap()
        XCTAssertTrue(webtoon.isSelected)
        XCTAssertTrue(note.waitForNonExistence(timeout: 5), "a picked mode needs no explaining")
        XCTAssertTrue(page(1, of: 3).waitForExistence(timeout: 5))
        snap("103-external-reader-webtoon")
        XCTAssertTrue(app.sliders["Brightness"].waitForExistence(timeout: 5))
        dismissReaderSheet()
        app.buttons["Close"].tap()
        row.tap()
        XCTAssertTrue(page(1, of: 3).waitForExistence(timeout: 15))
        revealReaderChrome()
        XCTAssertTrue(app.buttons["Reader settings"].waitForExistence(timeout: 5))
        app.buttons["Reader settings"].tap()
        XCTAssertTrue(webtoon.waitForExistence(timeout: 5))
        XCTAssertTrue(webtoon.isSelected, "the series reopens in webtoon mode")
        dismissReaderSheet()
        app.buttons["Close"].tap()

        // Download is also on the swipe, and the downloaded copy opens from the long-press.
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.swipeLeft()
        let download = app.buttons["Download"]
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        download.tap()

        // The Downloaded filter narrows the list to the chapter once its file is in.
        app.buttons["Sort and filter chapters"].tap()
        let downloaded = app.switches["Downloaded"]
        XCTAssertTrue(downloaded.waitForExistence(timeout: 5))
        // A list row's switch flips only when the knob is hit, not the label.
        downloaded.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(downloaded.value as? String, "1")
        app.buttons["Done"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter 2,'")).firstMatch.exists)
        snap("102-external-downloaded")

        row.press(forDuration: 1)
        let open = app.buttons["Open downloaded copy"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(page(1, of: 3).waitForExistence(timeout: 15))
    }

    /// An extension series links to AniList or MyAnimeList from its page, as a Komga series does.
    func testLinkExtensionSeriesToATracker() {
        openFixtureRepo(["-UITestTracking"])
        app.buttons["install-fixture.a"].tap()
        XCTAssertTrue(text("Installed · 1.4.12").waitForExistence(timeout: 10))
        openBrowseTab("sources")
        app.buttons["external-source-fixture.a"].tap()
        app.buttons["Fixture Popular One"].tap()
        let tracking = app.buttons["Tracking"]
        XCTAssertTrue(tracking.waitForExistence(timeout: 10))
        XCTAssertNotEqual(tracking.value as? String, "Linked")
        tracking.tap()

        let result = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ashen Tide: Lighthouse Days")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        result.tap()
        XCTAssertTrue(app.buttons["Unlink"].waitForExistence(timeout: 5))
        snap("109-external-tracking-linked")
        app.buttons["Done"].tap()
        XCTAssertTrue(tracking.waitForExistence(timeout: 5))
        XCTAssertEqual(tracking.value as? String, "Linked")
    }

    private func openFixtureChapter(_ extra: [String]) {
        openFixtureRepo(extra)
        app.buttons["install-fixture.a"].tap()
        XCTAssertTrue(text("Installed · 1.4.12").waitForExistence(timeout: 10))
        openBrowseTab("sources")
        app.buttons["external-source-fixture.a"].tap()
        app.buttons["Fixture Popular One"].tap()
        let chapter = app.buttons["Chapter 1"]
        XCTAssertTrue(chapter.waitForExistence(timeout: 10))
        chapter.tap()
    }

    /// The ⋯ menu stays open while the series page redraws under it. Each page a download fetches redraws the page, and a
    /// redraw used to rebuild the menu's toolbar item and close it a moment after it opened.
    /// The Download panel stays open while downloads redraw the page under it, and says the chapters are queued.
    func testDownloadPanelStaysOpenWhileThePageRedraws() {
        openFixtureRepo(["-UITestSlowPages"])
        app.buttons["install-fixture.a"].tap()
        XCTAssertTrue(text("Installed · 1.4.12").waitForExistence(timeout: 10))
        openBrowseTab("sources")
        app.buttons["external-source-fixture.a"].tap()
        app.buttons["Fixture Popular One"].tap()
        let chapter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter 1,'")).firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout: 10))

        app.buttons["Download chapters"].tap()
        let all = app.buttons["All chapters"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        XCTAssertTrue(all.waitForNonExistence(timeout: 5), "picking a row closes the panel")

        app.buttons["Download chapters"].tap()
        let next = app.buttons["Next chapter"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(next.exists, "the panel closed while the chapters were downloading")
        XCTAssertEqual(next.value as? String, "Queued")
        snap("108-external-download-panel-downloading")
        // Nothing is left to queue, so the row only closes the panel.
        next.tap()
        XCTAssertTrue(next.waitForNonExistence(timeout: 5))
    }

    func testMoreMenuStaysOpenWhileThePageRedraws() {
        openFixtureRepo(["-UITestSlowPages"])
        app.buttons["install-fixture.a"].tap()
        XCTAssertTrue(text("Installed · 1.4.12").waitForExistence(timeout: 10))
        openBrowseTab("sources")
        app.buttons["external-source-fixture.a"].tap()
        app.buttons["Fixture Popular One"].tap()
        let chapter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter 1,'")).firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout: 10))

        // Two chapters of eight pages at 0.4 s a page: the page redraws every 0.4 s for about six seconds.
        app.buttons["Download chapters"].tap()
        let all = app.buttons["All chapters"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()

        app.navigationBars.buttons["More"].tap()
        let migrate = app.buttons["Migrate"]
        XCTAssertTrue(migrate.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(migrate.exists, "the menu closed while the chapters were downloading")
        snap("107-external-more-menu-downloading")
        app.buttons["Edit categories"].tap()
        XCTAssertTrue(app.navigationBars["Categories"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
    }

    private var downloadBanner: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Couldn't download more pages")).firstMatch
    }

    /// The reader opens while the rest of the chapter is still downloading. That must not cancel the download,
    /// and changing the mode or the display settings meanwhile must not either.
    func testChapterOpensWithoutDownloadError() {
        openFixtureChapter(["-UITestSlowPages"])
        XCTAssertTrue(page(1, of: 8).waitForExistence(timeout: 15))
        snap("104-external-reader-downloading")
        // Bars start hidden. Changing mode or brightness in the sheet while pages are still arriving must not cancel the download.
        revealReaderChrome()
        let settings = app.buttons["Reader settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "buttons: \(app.buttons.allElementsBoundByIndex.map(\.label)) texts: \(app.staticTexts.allElementsBoundByIndex.map(\.label))")
        settings.tap()
        let webtoon = app.buttons["Webtoon"]
        XCTAssertTrue(webtoon.waitForExistence(timeout: 5))
        webtoon.tap()
        XCTAssertTrue(app.sliders["Brightness"].waitForExistence(timeout: 5))
        dismissReaderSheet()
        XCTAssertFalse(downloadBanner.waitForExistence(timeout: 6), "a cancelled or replaced load is not a failure")
        snap("105-external-reader-downloaded")
    }

    /// A real failure mid-chapter shows its reason, and Try again downloads the rest.
    func testDownloadFailureShowsReasonAndRetryRecovers() {
        openFixtureChapter(["-UITestSlowPages", "-UITestFlakyPage"])
        XCTAssertTrue(downloadBanner.waitForExistence(timeout: 15), String(app.debugDescription.prefix(3000)))
        XCTAssertTrue(downloadBanner.label.contains("The network connection was lost."), downloadBanner.label)
        snap("106-external-reader-failed")
        app.buttons["Try again"].tap()
        XCTAssertFalse(downloadBanner.waitForExistence(timeout: 6), "the retry fetched the missing page")
        XCTAssertTrue(page(1, of: 8).exists)
    }
}
