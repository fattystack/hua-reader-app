import XCTest

@MainActor
final class WebCheckUITests: ReaderUITestCase {
    func testFixtureCheckAutoClosesAndCopiesCookie() {
        app.launchArguments = [Library.empty.rawValue, "-UITestWebCheckFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        tab("More").tap()
        let label = app.staticTexts["webcheck-cookie"]
        XCTAssertTrue(label.waitForExistence(timeout: 10))
        app.buttons["Web check fixture"].tap()
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["webcheck.test"].exists)
        snap("100-webcheck-sheet")
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: done)
        wait(for: [gone], timeout: 20)
        XCTAssertTrue(label.waitForExistence(timeout: 5))
        XCTAssertEqual(label.label, "cookie: yes")
        snap("101-webcheck-passed")
    }
}
