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

        let download = app.buttons["Download Fixture Volume 1"]
        XCTAssertTrue(download.waitForExistence(timeout: 10))
        XCTAssertTrue(download.frame.width >= 43.99 && download.frame.height >= 43.99)  // fractional layout offsets give 43.99999
        snap("33-komga-download-idle")
        download.tap()

        let done = app.buttons["Downloaded Fixture Volume 1"]
        XCTAssertTrue(done.waitForExistence(timeout: 30))
        // Other rows are untouched.
        XCTAssertTrue(app.buttons["Download Fixture Volume 2"].exists)
        snap("34-komga-download-done")

        done.tap()
        XCTAssertTrue(page(1, of: 3).waitForExistence(timeout: 15))
    }
}
