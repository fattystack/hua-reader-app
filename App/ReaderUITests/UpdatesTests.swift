import XCTest

@MainActor
final class UpdatesTests: ReaderUITestCase {
    private func launchSeeded() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-UITestSeedUpdates", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
    }

    private func row(_ chapter: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", ", \(chapter)")).firstMatch
    }

    private func caption(_ text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", text)).firstMatch
    }

    func testListGroupsByDayAndOnlyNewChaptersClearsTheBell() {
        launchSeeded()

        let bell = app.buttons["Updates"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 10))
        XCTAssertEqual(bell.value as? String, "New chapters")

        // Same page, but the new chapters aren't on screen.
        openHistory()
        XCTAssertTrue(app.buttons["History"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["History"].isSelected)
        closeUpdates()
        XCTAssertTrue(bell.waitForExistence(timeout: 5))
        XCTAssertEqual(bell.value as? String, "New chapters")

        openUpdates()
        XCTAssertTrue(app.staticTexts["Today"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["New chapters"].isSelected)
        XCTAssertTrue(app.staticTexts["Yesterday"].exists)
        XCTAssertTrue(app.staticTexts["Checked 5 min ago · 6 new"].exists)
        XCTAssertTrue(app.buttons["Check for updates"].exists)
        XCTAssertFalse(app.staticTexts["No updates"].exists)
        XCTAssertEqual(row("Fixture Chapter One").value as? String, "Unread")
        snap("30-updates-list")

        closeUpdates()
        XCTAssertTrue(bell.waitForExistence(timeout: 5))
        XCTAssertNotEqual(bell.value as? String, "New chapters")
    }

    func testRowOpensItsChapter() {
        launchSeeded()
        openUpdates()

        // Komga streams, so the row goes straight to the reader.
        let volume = row("Fixture Volume 1")
        XCTAssertTrue(volume.waitForExistence(timeout: 10))
        volume.tap()
        XCTAssertTrue(page(1, of: 3).waitForExistence(timeout: 15))
        revealReaderChrome()
        app.buttons["Close"].tap()
        XCTAssertTrue(caption("· 5 new").waitForExistence(timeout: 5))
        XCTAssertNotEqual(volume.value as? String, "Unread")

        // Plain OPDS can only download.
        row("Fixture Chapter One").tap()
        XCTAssertTrue(app.buttons["Download"].waitForExistence(timeout: 10))
        closeUpdates()
        XCTAssertTrue(caption("· 4 new").waitForExistence(timeout: 5))
        snap("31-updates-read-rows")

        // Fell off the feed's first page since it was found: the feed is the closest we can get.
        row("Chapter 12").tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Chapter Two'")).firstMatch
            .waitForExistence(timeout: 10))
    }

    func testSwipeMarksAsReadAndDownloads() {
        launchSeeded()
        openUpdates()

        let chapter = row("Fixture Chapter One")
        XCTAssertTrue(chapter.waitForExistence(timeout: 10))
        chapter.swipeLeft()
        XCTAssertTrue(app.buttons["Download"].waitForExistence(timeout: 5))
        snap("32-updates-swipe")
        app.buttons["Mark as read"].tap()
        XCTAssertTrue(caption("· 5 new").waitForExistence(timeout: 5))

        chapter.swipeLeft()
        XCTAssertTrue(app.buttons["Download"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Mark as read"].exists)
        app.buttons["Download"].tap()

        // Once it's in the library the row opens it and has nothing left to download.
        tab("Library").tap()
        XCTAssertTrue(comicCard("Fixture Series").waitForExistence(timeout: 15))
        openUpdates()
        chapter.tap()
        XCTAssertTrue(page(1, of: 3).waitForExistence(timeout: 15))
    }

    func testLongPressAddsOpenSeries() {
        launchSeeded()
        openUpdates()

        let chapter = row("Fixture Chapter Two")
        XCTAssertTrue(chapter.waitForExistence(timeout: 10))
        chapter.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Open series"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Download"].exists)
        XCTAssertTrue(app.buttons["Mark as read"].exists)
        snap("33-updates-menu")
        app.buttons["Open series"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Chapter One'")).firstMatch
            .waitForExistence(timeout: 10))
    }
}
