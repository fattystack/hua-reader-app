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

    func tab(_ name: String) -> XCUIElement {
        app.tabBars.buttons[name]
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
