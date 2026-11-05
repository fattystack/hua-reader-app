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

    /// Browse's Sources tab, then the fixture source. Browse keeps its switcher tab, which is Extensions after an install.
    private func openFixtureGrid() {
        openBrowseTab("sources")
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

    /// Makes a category from More, so that adding a series asks where it goes.
    private func makeCategory(_ name: String) {
        tab("More").tap()
        app.buttons["Categories"].tap()
        let add = app.navigationBars.buttons["New category"] // the empty state has one too
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let field = app.textFields["Name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 5))
    }

    func testWithCategoriesAHoldAndTheSeriesPageAskForOne() {
        installFixtureSource()
        makeCategory("Reading")
        openFixtureGrid() // Browse opens on the extension's page; the helper pops to the switcher
        let dialog = app.descendants(matching: .any)["library-category-dialog"]

        // A hold opens the category dialog instead of adding at once.
        let cover = app.buttons["Fixture Popular Two"]
        cover.press(forDuration: 1.0)
        XCTAssertTrue(dialog.waitForExistence(timeout: 5), "with categories a hold asks first")
        XCTAssertTrue(dialog.buttons["Manage categories"].exists)
        // One category: the card is as tall as its heading, one row and the buttons. Its list used to take a fixed 400pt.
        XCTAssertLessThan(dialog.frame.height, 320, "the list fits its rows")
        snap("13-browse-category-dialog")
        let reading = dialog.buttons["Reading"] // More still lists a "Reading" row of its own
        reading.tap()
        XCTAssertTrue(reading.isSelected)
        snap("14-browse-category-picked")
        app.buttons["library-category-add"].tap()
        // The toast lasts 2s from the tap, which the dialog closing can use up: look for it first.
        XCTAssertTrue(app.staticTexts["Added to Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertEqual(cover.value as? String, "In Library")

        // The series page's button asks the same way, and Cancel adds nothing.
        app.buttons["Fixture Popular One"].tap()
        let add = app.buttons["Add to Library"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        app.buttons["library-category-cancel"].tap()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(add.exists, "Cancel leaves the series out of the Library")

        // Add with nothing picked files it under no category. The button reads Add either way.
        add.tap()
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["library-category-add"].label, "Add")
        app.buttons["library-category-add"].tap()
        XCTAssertTrue(app.buttons["In Library"].waitForExistence(timeout: 5))

        // All is the series in no category: Two, filed under Reading, shows under Reading only.
        // A Library card reads "Title, progress"; the Browse cover behind is the title alone, so it never matches.
        func card(_ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(title), ")).firstMatch
        }
        tab("Library").tap()
        XCTAssertTrue(app.buttons["All"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["All"].isSelected)
        XCTAssertTrue(card("Fixture Popular One").waitForExistence(timeout: 5))
        XCTAssertFalse(card("Fixture Popular Two").exists, "a series in a category is not under All")
        snap("15-library-all-uncategorized")
        // More's category list has a "Reading" row too; the pill is the one on screen.
        let pill = app.buttons.matching(identifier: "Reading").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(pill)
        pill?.tap()
        XCTAssertTrue(card("Fixture Popular Two").waitForExistence(timeout: 5))
        XCTAssertFalse(card("Fixture Popular One").exists, "a series in no category is not under Reading")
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
