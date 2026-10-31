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

    /// History is pushed from the clock in Library's navigation bar.
    func openHistory() {
        tab("Library").tap()
        let clock = app.buttons["History"].firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout: 5))
        clock.tap()
    }

    /// Updates is pushed from the bell in Library's navigation bar.
    func openUpdates() {
        tab("Library").tap()
        let bell = app.buttons["Updates"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 5))
        bell.tap()
    }

    func closeUpdates() {
        app.navigationBars.buttons.firstMatch.tap()
    }

    /// Browse's ⋯ menu. Switches to the Browse tab when the menu isn't on screen.
    func openBrowseActions() {
        let menu = app.buttons["Browse actions"]
        if !menu.waitForExistence(timeout: 2) { tab("Browse").tap() }
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
    }

    func openExtensions() {
        openBrowseActions()
        let identified = app.buttons["extensions-menu"]
        if identified.waitForExistence(timeout: 2) {
            identified.tap()
            return
        }
        let named = app.buttons["Extensions"]
        XCTAssertTrue(named.waitForExistence(timeout: 5))
        named.tap()
    }

    /// Closes the reader settings sheet: Done on the quick sheet, or a drag down from the navigation bar of
    /// the All reader settings or Chapters page.
    func dismissReaderSheet() {
        var fromPage = false
        for title in ["Reader", "Chapters"] {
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

    /// The library search field. The toolbar Search button presents it.
    func revealLibrarySearch() -> XCUIElement {
        let button = app.buttons["Search"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        return app.searchFields.firstMatch
    }
}
