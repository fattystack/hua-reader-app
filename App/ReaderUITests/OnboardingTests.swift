import XCTest

@MainActor
final class OnboardingTests: ReaderUITestCase {
    func testWelcomeThenThreeScreensThenGetStarted() {
        launch(.onboarding)
        XCTAssertTrue(app.staticTexts["Welcome to Mango Reader"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 5))
        snap("19-onboarding-0-welcome")

        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["Files on this device"].waitForExistence(timeout: 5))
        snap("20-onboarding-1-files")

        app.buttons["Next"].tap()
        XCTAssertTrue(app.staticTexts["Komga and Kavita"].waitForExistence(timeout: 5))
        snap("21-onboarding-2-servers")

        app.buttons["Next"].tap()
        XCTAssertTrue(app.staticTexts["Tracking and progress"].waitForExistence(timeout: 5))
        snap("22-onboarding-3-servers")

        app.buttons["Get started"].tap()
        XCTAssertTrue(app.staticTexts["Your library is empty"].waitForExistence(timeout: 5))
    }

    func testSkip() {
        launch(.onboarding)
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: 5))
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.staticTexts["Your library is empty"].waitForExistence(timeout: 5))
    }

    /// A cold start after the intro has been seen shows the logo, then gives way to the Library.
    func testColdStartShowsTheLogoThenTheLibrary() {
        launch(.seeded, extraArguments: ["-UITestShowSplash"])
        let splash = app.descendants(matching: .any)["launch-splash"]
        XCTAssertTrue(splash.waitForExistence(timeout: 10))
        snap("18-launch-splash")
        // Under -UITestShowSplash the splash waits for a tap instead of its timer.
        splash.tap()
        XCTAssertTrue(splash.waitForNonExistence(timeout: 5))
        XCTAssertTrue(tab("Library").waitForExistence(timeout: 5))
    }
}
