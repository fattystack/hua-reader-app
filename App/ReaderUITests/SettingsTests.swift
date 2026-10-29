import XCTest

@MainActor
final class SettingsTests: ReaderUITestCase {
    func testSettingsStorageAndCredits() {
        launch(.seeded)
        tab("More").tap()
        app.staticTexts["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Reader"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Default reading mode"].exists)
        XCTAssertTrue(app.switches["Page-turn haptics"].exists)
        snap("20-settings")

        app.staticTexts["Reader"].tap()
        let automatic = app.buttons["Automatic, Follows the pages"]
        XCTAssertTrue(automatic.waitForExistence(timeout: 5))
        XCTAssertTrue(automatic.isSelected)
        XCTAssertTrue(app.buttons["Right to Left, Manga"].exists)
        app.buttons["General"].tap()
        XCTAssertTrue(app.switches["Keep screen on"].waitForExistence(timeout: 5))
        app.buttons["Filter"].tap()
        XCTAssertTrue(app.switches["Night light"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.staticTexts["Storage"].tap()
        XCTAssertTrue(app.buttons["Clear image cache"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Comics"].exists)
        snap("21-storage")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.staticTexts["Credits"].tap()
        XCTAssertTrue(app.staticTexts["Copyright © 2024 Mihon Open Source Project"].waitForExistence(timeout: 5))
        snap("22-credits")

        app.swipeUp()
        app.staticTexts["Full license texts"].tap()
        app.staticTexts["Apache License 2.0 (Mihon, Komikku)"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Apache License'")).firstMatch
            .waitForExistence(timeout: 5))
        snap("23-apache-license")
    }
}
