import XCTest

@MainActor
final class SettingsTests: ReaderUITestCase {
    func testSettingsStorageAndCredits() {
        launch(.seeded)
        tab("More").tap()
        XCTAssertTrue(app.buttons["Reader"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Default reading mode"].exists)
        app.buttons["Reader"].tap()
        XCTAssertTrue(app.switches["Page-turn haptics"].waitForExistence(timeout: 5))
        snap("20-settings")

        let mode = app.buttons["Mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        XCTAssertEqual(mode.value as? String, "Automatic")
        XCTAssertEqual(app.buttons["Direction"].value as? String, "Right to left")
        XCTAssertTrue(app.switches["Keep screen on"].exists)
        XCTAssertTrue(app.switches["Night light"].exists)
        app.buttons["Scale"].tap()
        app.buttons["Fit width"].tap()
        XCTAssertTrue(app.buttons["Scale"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Reader"].tap()
        XCTAssertEqual(app.buttons["Scale"].value as? String, "Fit width") // saved, not just shown
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons["Advanced"].tap()
        app.staticTexts["Storage"].tap()
        XCTAssertTrue(app.buttons["Clear image cache"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Comics"].exists)
        snap("21-storage")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.staticTexts["About"].tap()
        app.staticTexts["Credits"].tap()
        XCTAssertTrue(app.staticTexts["Copyright © 2024 Mihon Open Source Project"].waitForExistence(timeout: 5))
        snap("22-credits")

        let fullLicenses = app.staticTexts["Full license texts"]
        for _ in 0..<4 where !fullLicenses.isHittable { app.swipeUp() }
        fullLicenses.tap()
        app.staticTexts["Apache License 2.0 (Mihon, Komikku)"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Apache License'")).firstMatch
            .waitForExistence(timeout: 5))
        snap("23-apache-license")
    }
}
