import XCTest

/// A bookmark tap shows at once but is written to the store only on the way out: on a chapter change, when the reader
/// closes and when the app leaves the foreground. Each test relaunches without a reset, so it checks the store.
@MainActor
final class BookmarkTests: ReaderUITestCase {
    private let language = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]

    private func openSampleChrome() {
        let card = comicCard("Ashen Tide") // a one-file group is titled by its seriesName
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        tapRead()
        showChrome()
    }

    /// The card of the two-chapter series `-UITestMigrate` seeds, then one of its chapters, in the reader with its bars up.
    private func openFixtureChapter(_ title: String) {
        let card = comicCard("Fixture Series (Scanlated)")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let chapter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout: 10))
        chapter.tap()
        tapRead()
        showChrome()
    }

    private func showChrome() {
        let first = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Page '")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Reader settings"].waitForExistence(timeout: 5))
    }

    private func relaunchKeepingLibrary() {
        app.terminate()
        app.launchArguments = ReaderUITestCase.keepLibrary // relaunch without reset
        app.launch()
    }

    /// Home, then a kill: what a force quit from the app switcher does. The kill alone would skip the background write.
    private func backgroundThenForceQuit() {
        XCUIDevice.shared.press(.home)
        // Suspended means the app has finished what it does on the way out. A background task can hold that off,
        // and by the timeout the write has long happened, so only the move out of the foreground is required.
        _ = app.wait(for: .runningBackgroundSuspended, timeout: 10)
        XCTAssertNotEqual(app.state, .runningForeground)
        relaunchKeepingLibrary()
    }

    func testBookmarkSurvivesBackgroundAndForceQuitAndSubtitleShows() {
        app.launchArguments = ["-UITestSeedLibrary", "-UITestSeries"] + language
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        openSampleChrome()
        XCTAssertTrue(app.staticTexts["Ashen Tide"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sample Manga"].exists)
        // The bookmark lives in the control bar.
        app.buttons["Bookmark page"].tap()
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5))
        snap("40-reader-bookmarked")

        backgroundThenForceQuit()
        openSampleChrome()
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5))
        app.buttons["Reader settings"].tap()
        XCTAssertTrue(app.buttons["Bookmarks"].waitForExistence(timeout: 5))
        app.buttons["Bookmarks"].tap()
        XCTAssertTrue(app.buttons["Page 1"].waitForExistence(timeout: 5))
        snap("41-reader-bookmarks-list")
    }

    func testBookmarkSurvivesClosingTheReader() {
        app.launchArguments = ["-UITestSeedLibrary", "-UITestSeries"] + language
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        openSampleChrome()
        app.buttons["Bookmark page"].tap()
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5))
        // Closed straight away, before the taps' own write is due.
        app.buttons["Back to library"].tap()
        XCTAssertTrue(app.buttons["read-button"].waitForExistence(timeout: 10))

        relaunchKeepingLibrary()
        openSampleChrome()
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5))
    }

    func testBookmarkStaysOnItsChapterAcrossAChapterChange() {
        app.launchArguments = ["-UITestSeedLibrary", "-UITestMigrate"] + language
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        openFixtureChapter("Fixture Vol. 1 (Scan)")
        app.buttons["Bookmark page"].tap()
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5))
        // Straight on to Vol. 2, whose saved page has no bookmark: the tap must stay with Vol. 1.
        app.buttons["Next chapter"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Bookmark page"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Remove bookmark"].exists)

        // The kill, with no close and no trip to the background: only the chapter change has written.
        relaunchKeepingLibrary()
        openFixtureChapter("Fixture Vol. 1 (Scan)")
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5))
    }

    func testRapidTapsShowAtOnceAndAreWrittenOnClose() {
        app.launchArguments = ["-UITestSeedLibrary", "-UITestSeries"] + language
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        openSampleChrome()
        let button = app.buttons["Bookmark page"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        // The same spot each time, measured from the app: the button's label flips with every tap, so a coordinate
        // taken from the button would look it up again and find nothing after the first.
        let frame = button.frame
        let spot = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
        spot.tap()
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5), "on at once")
        spot.tap()
        XCTAssertTrue(app.buttons["Bookmark page"].waitForExistence(timeout: 5), "off at once")
        for _ in 0..<5 { spot.tap() }
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5))
        app.buttons["Back to library"].tap()
        XCTAssertTrue(app.buttons["read-button"].waitForExistence(timeout: 10))

        relaunchKeepingLibrary()
        openSampleChrome()
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5))
    }
}
