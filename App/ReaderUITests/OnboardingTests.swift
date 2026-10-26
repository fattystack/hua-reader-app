import XCTest

@MainActor
final class OnboardingTests: ReaderUITestCase {
    func testThreeScreensThenGetStarted() {
        launch(.onboarding)
        XCTAssertTrue(app.staticTexts["Add comics from Files"].waitForExistence(timeout: 10))
        snap("20-onboarding-1-files")

        app.buttons["Next"].tap()
        XCTAssertTrue(app.staticTexts["Folders are coming soon"].waitForExistence(timeout: 5))
        snap("21-onboarding-2-folders")

        app.buttons["Next"].tap()
        XCTAssertTrue(app.staticTexts["Servers are coming soon"].waitForExistence(timeout: 5))
        snap("22-onboarding-3-servers")

        app.buttons["Get started"].tap()
        XCTAssertTrue(app.staticTexts["Your library is empty"].waitForExistence(timeout: 5))
    }

    func testSkip() {
        launch(.onboarding)
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.staticTexts["Your library is empty"].waitForExistence(timeout: 5))
    }
}
