import XCTest

/// Base class for UI tests: launches the app with a known library and captures named screenshots.
@MainActor
class ReaderUITestCase: XCTestCase {
    enum Library: String {
        case empty = "-UITestReset"
        case seeded = "-UITestSeedLibrary"
        case seededWithHistory = "-UITestSeedHistory"
        case onboarding = "-UITestShowOnboarding"
    }

    let app = XCUIApplication()

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
    }

    /// A relaunch that keeps the library from the launch before. It still has to name a UI test: without a `-UITest`
    /// argument the app is not under test and opens the user's own store instead of the test store, which looks empty.
    static let keepLibrary = ["-UITestKeepLibrary"]

    func launch(_ library: Library, extraArguments: [String] = []) {
        app.launchArguments = [library.rawValue] + extraArguments + ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
    }

    /// Attaches a screenshot that `scripts/ui-screenshots.sh` exports as `<name>.png`.
    func snap(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The menu band is the center third in every reading mode. Tapping it shows the bars.
    func revealReaderChrome() {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// Opens the reader from a comic's detail screen.
    func tapRead() {
        let button = app.buttons["read-button"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
    }

    /// The system tab bar, or the floating one in Classic.
    func tab(_ name: String) -> XCUIElement {
        let system = app.tabBars.buttons[name]
        return system.exists ? system : app.buttons["tab-\(name)"]
    }

    /// The one ☰ button in Library's header (UX 16). Closed it reads "History, updates, search and filter"; open, "Close menu".
    var libraryMenuButton: XCUIElement { app.buttons["library-menu"].firstMatch }

    /// Expands the header pill so History, Updates, Search and Filter are on screen.
    func openLibraryMenu() {
        tab("Library").tap()
        XCTAssertTrue(libraryMenuButton.waitForExistence(timeout: 5))
        if libraryMenuButton.label != "Close menu" { libraryMenuButton.tap() }
        XCTAssertTrue(app.buttons["Filter"].waitForExistence(timeout: 5))
    }

    /// History is the clock in Library's header menu; it lands on the Updates page's History segment.
    func openHistory() {
        openLibraryMenu()
        app.buttons["History"].firstMatch.tap()
        XCTAssertTrue(app.buttons["updates-segment-history"].waitForExistence(timeout: 5))
    }

    /// Updates is the bell in Library's header menu; it lands on the New chapters segment.
    func openUpdates() {
        openLibraryMenu()
        app.buttons["Updates"].firstMatch.tap()
        XCTAssertTrue(app.buttons["updates-segment-new"].waitForExistence(timeout: 5))
    }

    /// The Library filter sheet, from the header menu.
    func openLibraryFilter() {
        openLibraryMenu()
        app.buttons["Filter"].firstMatch.tap()
    }

    func closeUpdates() {
        app.navigationBars.buttons.firstMatch.tap()
    }

    /// One of Browse's switcher tabs ("sources", "extensions", "migrate"). Taps Browse in the tab bar until the switcher
    /// shows: once to select Browse from another tab, and again to pop a page Browse still has pushed.
    func openBrowseTab(_ name: String) {
        let button = app.buttons["browse-tab-\(name)"]
        for _ in 0..<3 where !button.waitForExistence(timeout: 2) { tab("Browse").tap() }
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }

    /// Browse's Extensions tab.
    func openExtensions() { openBrowseTab("extensions") }

    /// Closes the reader settings sheet: Done on the quick sheet, or a drag down from the navigation bar of
    /// the All reader settings or Chapters page.
    func dismissReaderSheet() {
        var fromPage = false
        for title in ["Bookmarks", "Chapters"] {
            let page = app.navigationBars[title]
            guard page.waitForExistence(timeout: 1) else { continue }
            fromPage = true
            // A quick swipe on the expanded page sometimes doesn't count as a dismiss; a full drag does.
            page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
            _ = page.waitForNonExistence(timeout: 3)
        }
        // Classic drops the full page back to the quick sheet, so it takes a second step.
        let sheet = app.descendants(matching: .any)["reader-quick-sheet"].firstMatch
        if sheet.waitForExistence(timeout: 1) {
            let done = sheet.buttons["Done"]
            if done.exists { done.tap() } else { sheet.swipeDown() }
            _ = sheet.waitForNonExistence(timeout: 3)
        } else if !fromPage {
            app.swipeDown()
        }
    }

    /// The reader's page element, whatever its accessibility element type.
    func page(_ number: Int, of count: Int) -> XCUIElement {
        app.descendants(matching: .any)["Page \(number) of \(count)"].firstMatch
    }

    /// A library grid card, matched by the start of its accessibility label (the title).
    func comicCard(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// The library search field. Search in the header menu presents it under the bar.
    func revealLibrarySearch() -> XCUIElement {
        openLibraryMenu()
        app.buttons["Search"].firstMatch.tap()
        return app.textFields["Search your library"]
    }
}
