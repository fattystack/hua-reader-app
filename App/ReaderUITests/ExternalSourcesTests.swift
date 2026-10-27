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
        tab("More").tap()
        app.buttons["External Sources"].tap()
        XCTAssertTrue(app.staticTexts["No Repositories Added"].waitForExistence(timeout: 5))
        snap("90-external-empty")

        app.buttons["Add Repository"].tap()
        let notice = app.alerts.firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertTrue(notice.staticTexts["External sources are made by third parties. You are responsible for what you add and read."].exists)
        notice.buttons["I Understand"].tap()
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
        app.navigationBars.buttons.firstMatch.tap()

        row.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["No Repositories Added"].waitForExistence(timeout: 5))
    }
}
