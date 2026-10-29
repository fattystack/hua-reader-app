import XCTest

@MainActor
final class WebCheckUITests: ReaderUITestCase {
    func testFixtureCheckCopiesCookieWhenDone() {
        app.launchArguments = [Library.empty.rawValue, "-UITestWebCheckFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        tab("More").tap()
        let label = app.staticTexts["webcheck-cookie"]
        XCTAssertTrue(label.waitForExistence(timeout: 10))
        app.buttons["Web check fixture"].tap()
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["webcheck.test"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Back"].exists)
        XCTAssertTrue(app.buttons["Forward"].exists)
        XCTAssertTrue(app.buttons["Reload"].exists)
        XCTAssertTrue(app.buttons["Open in Safari"].exists)
        snap("100-webcheck-sheet")
        // The fixture page sets cf_clearance itself after a short delay. Done is what copies it.
        let passed = app.webViews.staticTexts["Passed"]
        if !passed.waitForExistence(timeout: 15) {
            Thread.sleep(forTimeInterval: 4)
        }
        done.tap()
        let copied = expectation(for: NSPredicate(format: "label == %@", "cookie: yes"), evaluatedWith: label)
        wait(for: [copied], timeout: 10)
        snap("101-webcheck-passed")
    }
}
