import XCTest

/// Saving a series from an installed source: the series page button, a hold on a Browse cover, the badge, the Library tab
/// and what happens after a relaunch or an uninstall. The fixture source answers; no real package runs.
@MainActor
final class ExternalLibraryTests: ReaderUITestCase {
    private func installFixtureSource() {
        app.launchArguments = ["-UITestReset", "-UITestExternalRepoFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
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

        // A switch: one tap removes, with nothing to confirm.
        saved.tap()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 5), "removing flips the button back at once")
        XCTAssertFalse(app.buttons["Remove from Library"].exists, "no confirmation")
        snap("03-series-removed")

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

    func testHoldInBrowseAddsAndRemovesWithoutAMenu() {
        installFixtureSource()
        openFixtureGrid()
        snap("10-browse-grid")

        let cover = app.buttons["Fixture Popular Two"]
        cover.press(forDuration: 1.0)
        XCTAssertTrue(app.staticTexts["Added to Library"].waitForExistence(timeout: 5), "a hold adds at once")
        snap("11-browse-added-toast")
        XCTAssertEqual(cover.value as? String, "In Library")
        XCTAssertFalse(app.buttons["Add to Library"].exists, "no menu to pick from")
        XCTAssertFalse(app.buttons["In Library"].waitForExistence(timeout: 2), "the release that ends the hold does not open the series")

        cover.press(forDuration: 1.0)
        XCTAssertTrue(app.staticTexts["Removed from Library"].waitForExistence(timeout: 5), "holding again takes it out")
        XCTAssertFalse(app.buttons["Remove from Library"].exists, "nothing to confirm")
        XCTAssertNotEqual(cover.value as? String, "In Library")
        snap("12-browse-removed-toast")

        cover.tap()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 10), "a plain tap still opens the series page")
    }

    func testUninstalledSourceStaysListedAsNotInstalled() {
        installFixtureSource()
        openFixtureGrid()
        app.buttons["Fixture Popular One"].press(forDuration: 1.0)
        XCTAssertTrue(app.staticTexts["Added to Library"].waitForExistence(timeout: 5))

        openExtensions()
        let installed = app.staticTexts["Sample Source A"].firstMatch
        XCTAssertTrue(installed.waitForExistence(timeout: 5))
        installed.swipeLeft()
        app.buttons["Uninstall"].tap()

        tab("Library").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Source not installed")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        snap("20-library-source-not-installed")
        row.tap() // nothing to open, and no crash
        XCTAssertTrue(tab("Library").isSelected)
    }
}
