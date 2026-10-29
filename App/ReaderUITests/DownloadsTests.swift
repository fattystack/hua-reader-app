import XCTest

@MainActor
final class DownloadsTests: ReaderUITestCase {
    func testDownloadAllShowsInLibraryAndStorage() {
        app.launchArguments = ["-UITestReset", "-UITestOPDSFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        tab("Browse").tap()
        app.buttons["Fixture Library, opds.test"].tap()
        app.buttons["All Comics"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Chapter One'")).firstMatch
            .waitForExistence(timeout: 10))

        app.buttons["Download options"].tap()
        XCTAssertTrue(app.buttons["Download Range…"].waitForExistence(timeout: 5))
        snap("30-download-menu")
        app.buttons["Download All"].tap()

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Downloads"].tap()
        let series = app.descendants(matching: .any)["storage-All Comics"]
        XCTAssertTrue(series.waitForExistence(timeout: 30))
        expectation(for: NSPredicate(format: "label CONTAINS '3 comics'"), evaluatedWith: series)
        waitForExpectations(timeout: 30)
        snap("31-downloads")

        tab("Library").tap()
        let librarySeries = comicCard("All Comics")
        XCTAssertTrue(librarySeries.waitForExistence(timeout: 30))
        librarySeries.tap()
        for title in ["Fixture Chapter One", "Fixture Chapter Two", "Hidden Chapter Three"] {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch.waitForExistence(timeout: 10), title)
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        // Everything is in the library now, so Download Range has nothing left to offer.
        tab("Browse").tap()
        // Browse still shows the Downloads screen; go back to the server list.
        if !app.buttons["Fixture Library, opds.test"].waitForExistence(timeout: 3) {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        app.buttons["Fixture Library, opds.test"].tap()
        app.buttons["All Comics"].tap()
        XCTAssertTrue(app.buttons["Download options"].waitForExistence(timeout: 10))
        app.buttons["Download options"].tap()
        app.buttons["Download Range…"].tap()
        XCTAssertTrue(app.staticTexts["Everything here is already in your library."].waitForExistence(timeout: 10))
        snap("32-nothing-to-download")
        app.buttons["OK"].tap()
        XCTAssertTrue(app.buttons["Download options"].exists)
    }
}
