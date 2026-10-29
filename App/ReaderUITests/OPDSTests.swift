import XCTest

@MainActor
final class OPDSTests: ReaderUITestCase {
    func testBrowseSearchAndDownload() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        tab("Browse").tap()
        XCTAssertTrue(app.buttons["Fixture Library, opds.test"].waitForExistence(timeout: 10))
        snap("20-opds-servers")
        app.buttons["Fixture Library, opds.test"].tap()

        app.buttons["All Comics"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Chapter One'")).firstMatch
            .waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Load more"].exists || app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'Hidden Chapter Three'")).firstMatch.waitForExistence(timeout: 10))
        snap("21-opds-feed")

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("two\n")
        let two = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Chapter Two'")).firstMatch
        XCTAssertTrue(two.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Chapter One'")).firstMatch.exists)
        two.tap()

        let download = app.buttons["Download"]
        XCTAssertTrue(download.waitForExistence(timeout: 10))
        snap("22-opds-detail")
        download.tap()
        XCTAssertTrue(app.buttons["Added to Library"].waitForExistence(timeout: 30))

        tab("Library").tap()
        // One downloaded chapter is a series named for the feed it came from.
        XCTAssertTrue(comicCard("All Comics").waitForExistence(timeout: 10))
        snap("23-opds-downloaded")
    }
}
