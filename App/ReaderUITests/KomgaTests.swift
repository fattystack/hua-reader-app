import XCTest

@MainActor
final class KomgaTests: ReaderUITestCase {
    func testBrowseReadAndSyncProgress() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        tab("Browse").tap()
        app.buttons["Fixture Komga, komga.test"].tap()
        app.buttons["Fixture Manga"].tap()
        let series = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        snap("30-komga-series")
        series.tap()

        func book(_ label: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        XCTAssertTrue(book("Fixture Volume 2, Page 2 of 3").waitForExistence(timeout: 10))
        let first = book("Fixture Volume 1, Unread")
        XCTAssertTrue(first.exists)
        snap("31-komga-books")

        // Server progress opens the reader on the saved page.
        book("Fixture Volume 2, Page 2 of 3").tap()
        XCTAssertTrue(page(2, of: 3).waitForExistence(timeout: 15))
        revealReaderChrome()
        app.buttons["Close"].tap()

        // Turning a page is PATCHed to the server; the list reads it back.
        first.tap()
        let one = page(1, of: 3)
        XCTAssertTrue(one.waitForExistence(timeout: 15))
        snap("32-komga-reader")
        one.swipeLeft()
        XCTAssertTrue(page(2, of: 3).waitForExistence(timeout: 5))
        revealReaderChrome()
        app.buttons["Close"].tap()
        XCTAssertTrue(book("Fixture Volume 1, Page 2 of 3").waitForExistence(timeout: 10))
    }

    func testOpeningAndClosingAReadBookKeepsItRead() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        tab("Browse").tap()
        app.buttons["Fixture Komga, komga.test"].tap()
        app.buttons["Fixture Manga"].tap()
        let series = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Another Series'")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()

        let read = app.buttons["Other Volume 1, Read"]
        XCTAssertTrue(read.waitForExistence(timeout: 10))
        read.tap()
        XCTAssertTrue(page(1, of: 3).waitForExistence(timeout: 15))
        revealReaderChrome()
        app.buttons["Close"].tap()
        // A stray PATCH would have stored {page: 1, completed: false} and the row would read "Page 1 of 3".
        XCTAssertTrue(read.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Other Volume 1, Page 1 of 3"].exists)
    }
}
