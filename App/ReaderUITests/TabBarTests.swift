import XCTest

@MainActor
final class TabBarTests: ReaderUITestCase {
    func testOnlyLibraryBrowseAndMoreAreTabs() {
        launch(.seeded)
        for name in ["Library", "Browse", "More"] {
            XCTAssertTrue(tab(name).waitForExistence(timeout: 10), name)
        }
        for name in ["History", "Updates"] { XCTAssertFalse(tab(name).exists, name) }
        snap("70-tab-bar-library")

        // Both open from Library's header menu instead: one Updates page, the clock on its History segment.
        openHistory()
        XCTAssertTrue(app.navigationBars["Updates"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["updates-segment-history"].isSelected)
        closeUpdates()
        openUpdates()
        XCTAssertTrue(app.navigationBars["Updates"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["updates-segment-new"].isSelected)
    }

    func testBarSitsOnTheEdgeGapAndClearsPushedPages() {
        launch(.seededWithHistory, extraArguments: ["-UITestOPDSFixture"])
        let floating = app.buttons["tab-Browse"]
        tab("Browse").tap()
        if floating.exists { // the 52pt item sits 6pt inside the bar, the bar 34pt above the screen edge
            XCTAssertEqual(app.windows.firstMatch.frame.maxY - floating.frame.maxY, 40, accuracy: 1)
        }
        app.buttons["Fixture Komga, komga.test"].tap()
        app.buttons["Fixture Manga"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch.tap()
        let resume = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH 'Start reading' OR label BEGINSWITH 'Continue' OR label BEGINSWITH 'Read again'"
        )).firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(resume.frame.maxY, tab("Browse").frame.minY)
        snap("73-tab-bar-series")
    }

    func testTopLevelScreensUseTwentyPointMargins() {
        launch(.seeded)
        let cover = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sample Manga")).firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 10))
        XCTAssertEqual(cover.frame.minX, 20, accuracy: 0.5)
        // Library's title is the Manga / Novels switch in the bar's leading slot, not a bar title.
        XCTAssertTrue(app.navigationBars.buttons["library-section"].exists)

        tab("Browse").tap()
        let browseTabs = app.otherElements["browse-tabs"]
        XCTAssertTrue(browseTabs.waitForExistence(timeout: 5))
        // The glass capsule starts at the 20pt margin and its tabs 4pt inside it. Measured on the first tab: the
        // container's own frame is the glass's on some iOS versions and its tabs' on others.
        XCTAssertEqual(app.buttons["browse-tab-sources"].frame.minX, 20 + 4, accuracy: 0.5)
        // `.inlineLarge` draws the title inside the bar, at the bar's own 16pt inset, which `layoutMargins` doesn't reach.
        let browseTitle = barTitle("Browse")
        XCTAssertTrue(browseTitle.waitForExistence(timeout: 5))
        // Kept as a frame: the element would be looked up again on the More page, where there is no Browse title.
        let browseTitleFrame = browseTitle.frame
        XCTAssertEqual(browseTitleFrame.minX, 16, accuracy: 0.5)
        snap("71-tab-bar-browse")

        tab("More").tap()
        let moreRow = app.buttons["Download queue"]
        XCTAssertTrue(moreRow.waitForExistence(timeout: 5))
        XCTAssertEqual(moreRow.frame.minX, 20, accuracy: 0.5)
        assertTabTitle("More", matches: browseTitleFrame)
        snap("72-tab-bar-more")
    }

    /// A tab's `.inlineLarge` title: the text with that label in the top band of the screen. Newer iOS no longer lists
    /// it under the navigation bar's own elements, and the tab bar carries a label of the same name at the bottom.
    private func barTitle(_ name: String) -> XCUIElement {
        let texts = app.staticTexts.matching(NSPredicate(format: "label == %@", name))
        _ = texts.firstMatch.waitForExistence(timeout: 5)
        return texts.allElementsBoundByIndex.first { $0.frame.minY < 140 } ?? texts.firstMatch
    }

    /// Every tab's title sits in the bar where Browse's does: `tabTitle` on each root page.
    private func assertTabTitle(_ name: String, matches reference: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        let title = barTitle(name)
        XCTAssertTrue(title.waitForExistence(timeout: 5), "\(name) title in the bar", file: file, line: line)
        XCTAssertEqual(title.frame.minX, reference.minX, accuracy: 0.5, "\(name) title x", file: file, line: line)
        XCTAssertEqual(title.frame.midY, reference.midY, accuracy: 1, "\(name) title y", file: file, line: line)
    }
}
