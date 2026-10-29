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

    func testChapterJumpsReopenThePageYouLeft() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        tab("Browse").tap()
        app.buttons["Fixture Komga, komga.test"].tap()
        app.buttons["Fixture Manga"].tap()
        let series = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()

        // Volume 1 was unread when the series screen loaded, so its list progress is page 1.
        let first = app.buttons.matching(NSPredicate(format: "label == %@", "Fixture Volume 1, Unread")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        // The series list under the cover has a "Page 2 of 3" row for Volume 2, so ask for the reader's own element.
        func readerPage(_ number: Int) -> XCUIElement { app.otherElements["Page \(number) of 3"] }
        let one = readerPage(1)
        XCTAssertTrue(one.waitForExistence(timeout: 15))
        one.swipeLeft()
        XCTAssertTrue(readerPage(2).waitForExistence(timeout: 5))

        // Chapter jumps live in All reader settings. One step each way reaches the end of this two-chapter series.
        func jump(_ identifier: String) {
            if !app.buttons["Reader settings"].exists { revealReaderChrome() }
            app.buttons["Reader settings"].tap()
            XCTAssertTrue(app.buttons["All reader settings"].waitForExistence(timeout: 5))
            app.buttons["All reader settings"].tap()
            let button = app.buttons[identifier]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertTrue(button.isEnabled)
            button.tap()
            let deadline = Date().addingTimeInterval(20)
            while Date() < deadline {
                if !app.buttons["Reader settings"].exists { revealReaderChrome() }
                guard app.buttons["Reader settings"].waitForExistence(timeout: 2) else { continue }
                app.buttons["Reader settings"].tap()
                guard app.buttons["All reader settings"].waitForExistence(timeout: 3) else { continue }
                app.buttons["All reader settings"].tap()
                let again = app.buttons[identifier]
                if again.waitForExistence(timeout: 3), !again.isEnabled {
                    dismissReaderSheet()
                    return
                }
                dismissReaderSheet()
                Thread.sleep(forTimeInterval: 0.3)
            }
            XCTFail("\(identifier) never reached the other end of the series")
        }
        jump("next-chapter")
        jump("previous-chapter")
        // Before the fix this reopened on page 1, and the next swipe PATCHed that page over the server's.
        XCTAssertTrue(readerPage(2).waitForExistence(timeout: 10))

        // Leaving page 2 for another chapter saved it: the list reloads on Close and reads it back.
        if !app.buttons["Close"].exists { revealReaderChrome() }
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Fixture Volume 1, Page 2 of 3"].waitForExistence(timeout: 10))
    }
}
