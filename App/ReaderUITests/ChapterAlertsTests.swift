import XCTest

/// Notification delivery can't be asserted from XCUITest; this covers the fetch + diff path end to end.
@MainActor
final class ChapterAlertsTests: ReaderUITestCase {
    func testRefreshRunsTwiceWithoutNewChapters() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-UITestChapterAlerts", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let report = app.staticTexts["chapterAlertsReport"]
        XCTAssertTrue(report.waitForExistence(timeout: 30))
        // One Komga server-wide key plus the OPDS "All Comics" sub-catalog; first run is a baseline, second finds nothing.
        XCTAssertEqual(report.label, "tracked=2 new1=0 new2=0")
    }
}
