import XCTest

/// Imports a generated PDF and a corrupt CBZ at launch (DEBUG fixture), so no Files picker is needed.
final class ImportTests: ReaderUITestCase {
    func testPDFImportsAndCorruptFileShowsError() {
        app.launchArguments = [Library.empty.rawValue, "-UITestImportFixtures", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 30))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Broken.cbz'")).firstMatch.exists)
        snap("30-import-error")
        alert.buttons["OK"].tap()

        XCTAssertTrue(comicCard("Sample PDF").waitForExistence(timeout: 5))
        XCTAssertFalse(comicCard("Broken").exists)
        snap("31-import-pdf-library")
    }
}
