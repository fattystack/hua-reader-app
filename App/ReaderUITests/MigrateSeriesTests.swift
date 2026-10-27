import XCTest

@MainActor
final class MigrateSeriesTests: ReaderUITestCase {
    private func launchMigrate(seeded: Bool) {
        app.launchArguments = (seeded ? ["-UITestSeedLibrary", "-UITestMigrate"] : ["-UITestReset"])
            + ["-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        tab("Browse").tap()
        app.buttons["Migrate"].firstMatch.tap()
    }

    func testEmptyState() {
        launchMigrate(seeded: false)
        XCTAssertTrue(app.staticTexts["No Server Series"].waitForExistence(timeout: 10))
        snap("60-migrate-empty")
    }

    func testMigrateKeepsProgress() {
        launchMigrate(seeded: true)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Series (Scanlated)'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        snap("61-migrate-series")
        row.tap()
        let match = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        snap("62-migrate-matches")
        match.tap()
        app.buttons["Migrate"].tap()
        XCTAssertTrue(app.staticTexts["Migration"].waitForExistence(timeout: 10))
        snap("63-migrate-done")
        app.buttons["OK"].tap()
        // The library now shows the chapter under the target source's title, still read.
        tab("Library").tap()
        XCTAssertTrue(comicCard("Fixture Volume 1").waitForExistence(timeout: 10))
    }
}
