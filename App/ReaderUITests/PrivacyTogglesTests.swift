import XCTest

@MainActor
final class PrivacyTogglesTests: ReaderUITestCase {
    /// A list row's switch only flips when the knob is hit, not the label.
    private func flip(_ toggle: XCUIElement) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
    }

    func testIncognitoReadingLeavesProgressUntouched() {
        launch(.seededWithHistory)
        tab("More").tap()
        let incognito = app.switches["Incognito"]
        XCTAssertTrue(incognito.waitForExistence(timeout: 10))
        flip(incognito)
        XCTAssertEqual(incognito.value as? String, "1")
        snap("50-more-privacy")

        tab("Library").tap()
        let card = comicCard("Sample Manga")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        tapRead()
        let start = page(4, of: 8)
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.swipeRight() // right-to-left book: swipe right is the next page
        XCTAssertTrue(page(5, of: 8).waitForExistence(timeout: 5))
        page(5, of: 8).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.images["Incognito"].waitForExistence(timeout: 5))
        snap("51-reader-incognito")
        app.buttons["Back to library"].tap()

        openHistory()
        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Page 4 of 8")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Page 5 of 8")).firstMatch.exists)
    }

    func testDownloadedOnlyHidesServers() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        tab("Browse").tap()
        let server = app.buttons["Fixture Komga, komga.test"]
        XCTAssertTrue(server.waitForExistence(timeout: 10))

        tab("More").tap()
        flip(app.switches["Downloaded only"])
        tab("Browse").tap()
        XCTAssertTrue(app.buttons["Import from Files and iCloud Drive"].waitForExistence(timeout: 5))
        XCTAssertFalse(server.exists)
        snap("52-browse-downloaded-only")
    }
}
