import XCTest

@MainActor
final class UpdatesTests: ReaderUITestCase {
    func testUpdatesListGroupsByDayAndOpensTheChapter() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-UITestSeedUpdates", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        // Closed, the ☰ carries the new-chapters badge for VoiceOver.
        XCTAssertTrue(libraryMenuButton.waitForExistence(timeout: 10))
        XCTAssertEqual(libraryMenuButton.value as? String, "Collapsed, new chapters")
        openLibraryMenu()
        XCTAssertEqual(app.buttons["Updates"].firstMatch.value as? String, "New chapters")
        openUpdates()
        XCTAssertTrue(app.buttons["updates-segment-new"].isSelected)
        XCTAssertTrue(app.staticTexts["Today"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Yesterday"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Checked 5 minutes ago'")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["No updates"].exists)
        snap("30-updates-list")

        // A row opens that chapter's page, not the feed; the row then counts as read.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Chapter One'")).firstMatch
        XCTAssertTrue(row.label.hasSuffix("New"))
        row.tap()
        XCTAssertTrue(app.navigationBars["Fixture Chapter One"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Chapter Two'")).firstMatch.exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertFalse(row.label.hasSuffix("New"))

        // Seen: back in Library, the ☰ no longer carries the dot.
        closeUpdates()
        XCTAssertTrue(libraryMenuButton.waitForExistence(timeout: 5))
        XCTAssertEqual(libraryMenuButton.value as? String, "Collapsed")
    }

    /// The clock lands on History without marking the new chapters seen.
    func testHistorySegmentKeepsTheBadge() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-UITestSeedUpdates", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        openHistory()
        XCTAssertTrue(app.buttons["updates-segment-history"].isSelected)
        XCTAssertTrue(app.staticTexts["No reading history"].waitForExistence(timeout: 5))
        snap("31-updates-history-segment")
        closeUpdates()
        XCTAssertTrue(libraryMenuButton.waitForExistence(timeout: 5))
        XCTAssertEqual(libraryMenuButton.value as? String, "Collapsed, new chapters")

        // Switching to New chapters is a visit.
        openHistory()
        app.buttons["updates-segment-new"].tap()
        XCTAssertTrue(app.staticTexts["Today"].waitForExistence(timeout: 10))
        closeUpdates()
        XCTAssertTrue(libraryMenuButton.waitForExistence(timeout: 5))
        XCTAssertEqual(libraryMenuButton.value as? String, "Collapsed")
    }
}
