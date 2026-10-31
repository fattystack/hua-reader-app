import XCTest

@MainActor
final class ChapterDownloadTests: ReaderUITestCase {
    func testRowDownloadButtonReachesDownloaded() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        tab("Browse").tap()
        app.buttons["Fixture Komga, komga.test"].tap()
        app.buttons["Fixture Manga"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch.tap()

        // No icon on the row: Download is on the swipe.
        let row = app.buttons["Fixture Volume 1, Unread"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        snap("33-komga-download-idle")
        row.swipeLeft()
        let download = app.buttons["Download"]
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        download.tap()

        // Downloaded is a filter, not a glyph: the row stays as it is and the filter sheet narrows the list to it.
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        app.buttons["Sort and filter chapters"].tap()
        let downloaded = app.switches["Downloaded"]
        XCTAssertTrue(downloaded.waitForExistence(timeout: 5))
        // A list row's switch flips only when the knob is hit, not the label.
        downloaded.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(downloaded.value as? String, "1")
        app.buttons["Done"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the downloaded chapter passes the filter")
        XCTAssertFalse(app.buttons["Fixture Volume 2, Page 2 of 3"].exists, "the others are hidden")
        snap("34-komga-download-done")

        // The downloaded copy opens from the long-press.
        row.press(forDuration: 1)
        let open = app.buttons["Open downloaded copy"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(page(1, of: 3).waitForExistence(timeout: 15))
    }
}
