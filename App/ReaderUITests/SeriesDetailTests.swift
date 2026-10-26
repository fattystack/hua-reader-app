import XCTest

@MainActor
final class SeriesDetailTests: ReaderUITestCase {
    func testLibraryComicOpensDetailThenReader() {
        launch(.seeded)
        let card = comicCard("Sample Manga")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        XCTAssertTrue(app.staticTexts["Sample Manga"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["read-button"].exists)
        snap("60-comic-detail")
        tapRead()
        XCTAssertTrue(page(1, of: 8).waitForExistence(timeout: 10))
    }

    func testContextMenuStillWorks() {
        launch(.seeded)
        let card = comicCard("Sample Webtoon")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Mark as Unread"].exists)
    }

    func testOPDSEntryDetail() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        tab("Browse").tap()
        XCTAssertTrue(app.buttons["Fixture Library, opds.test"].waitForExistence(timeout: 10))
        app.buttons["Fixture Library, opds.test"].tap()
        app.buttons["All Comics"].tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Chapter One'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        XCTAssertTrue(app.buttons["Download"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Fixture Author"].exists)
        snap("61-opds-detail")
    }
}
