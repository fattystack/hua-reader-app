import XCTest

/// Saving a series from an installed source: the series page button, a long-press in Browse, the badge, the Library tab
/// and what happens after a relaunch or an uninstall. The fixture source answers; no real package runs.
@MainActor
final class ExternalLibraryTests: ReaderUITestCase {
    private func installFixtureSource() {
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
    }

    private func openFixtureGrid() {
        tab("Browse").tap()
        app.buttons["external-source-fixture.a"].tap()
        XCTAssertTrue(app.buttons["Fixture Popular One"].waitForExistence(timeout: 10))
    }

    /// Relaunches without `-UITestReset`, so the Library and the installed source are what the first run left behind.
    /// `-UITestExternalRepoFixture` would wipe the installed source at launch; the source fixture only answers for it.
    private func relaunch() {
        app.terminate()
        app.launchArguments = ["-UITestExternalSourceFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
    }

    private func libraryRow(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    func testSeriesPageButtonAddsRemovesAndSurvivesRelaunch() {
        installFixtureSource()
        openFixtureGrid()
        app.buttons["Fixture Popular One"].tap()
        let add = app.buttons["Add to Library"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        snap("01-series-add-to-library")

        add.tap()
        XCTAssertTrue(app.staticTexts["Added to Library"].waitForExistence(timeout: 5))
        let saved = app.buttons["In Library"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.7) // let the toast slide in so the screenshot shows it settled
        snap("02-series-in-library")

        saved.tap()
        let confirm = app.buttons["Remove from Library"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        snap("03-series-remove-confirm")
        confirm.tap()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 5), "removing flips the button back at once")

        app.buttons["Add to Library"].tap()
        XCTAssertTrue(app.buttons["In Library"].waitForExistence(timeout: 5))

        tab("Library").tap()
        XCTAssertTrue(libraryRow("Fixture Popular One").waitForExistence(timeout: 5))
        snap("04-library-saved-external")

        relaunch()
        tab("Library").tap()
        let row = libraryRow("Fixture Popular One")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "still saved after a relaunch")
        snap("05-library-after-relaunch")
        row.tap()
        XCTAssertTrue(app.buttons["In Library"].waitForExistence(timeout: 10), "opens the series page again")
    }

    func testLongPressInBrowseAddsAndASavedCoverGetsAMenu() {
        installFixtureSource()
        openFixtureGrid()
        snap("10-browse-grid")

        let cover = app.buttons["Fixture Popular Two"]
        cover.press(forDuration: 1.0)
        XCTAssertTrue(app.staticTexts["Added to Library"].waitForExistence(timeout: 5))
        snap("11-browse-added-toast")
        XCTAssertEqual(cover.value as? String, "In Library")

        cover.press(forDuration: 1.0)
        let remove = app.buttons["Remove from Library"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Open"].exists)
        snap("12-browse-context-menu")

        app.buttons["Open"].tap()
        XCTAssertTrue(app.buttons["In Library"].waitForExistence(timeout: 10), "Open goes to the series page, which knows it is saved")
        app.navigationBars.buttons.firstMatch.tap()

        cover.press(forDuration: 1.0)
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        XCTAssertNotEqual(cover.value as? String, "In Library")
        snap("13-browse-removed")
    }

    func testUninstalledSourceStaysListedAsNotInstalled() {
        installFixtureSource()
        openFixtureGrid()
        app.buttons["Fixture Popular One"].press(forDuration: 1.0)
        XCTAssertTrue(app.staticTexts["Added to Library"].waitForExistence(timeout: 5))

        tab("More").tap()
        // Classic lists draw section headers in capitals.
        let installedHeader = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Installed")).firstMatch
        for _ in 0..<3 where !installedHeader.exists { app.navigationBars.buttons.firstMatch.tap() }
        app.staticTexts["Sample Source A"].firstMatch.swipeLeft()
        app.buttons["Uninstall"].tap()

        tab("Library").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Source not installed")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        snap("20-library-source-not-installed")
        row.tap() // nothing to open, and no crash
        XCTAssertTrue(tab("Library").isSelected)
    }
}
