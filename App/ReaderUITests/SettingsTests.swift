import XCTest

@MainActor
final class SettingsTests: ReaderUITestCase {
    func testSettingsStorageAndCredits() {
        launch(.seeded)
        tab("More").tap()
        XCTAssertTrue(app.buttons["Reader"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Default reading mode"].exists)
        app.buttons["Reader"].tap()
        // The light-novel defaults come first, so the reader's own switches sit further down the page.
        let haptics = app.switches["Page-turn haptics"]
        for _ in 0..<6 where !haptics.waitForExistence(timeout: 1) { app.swipeUp() }
        XCTAssertTrue(haptics.exists)
        snap("20-settings")
        for _ in 0..<6 where !app.buttons["Mode"].isHittable { app.swipeDown() }

        let mode = app.buttons["Mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        XCTAssertEqual(mode.value as? String, "Automatic")
        XCTAssertEqual(app.buttons["Direction"].value as? String, "Right to left")
        XCTAssertTrue(app.switches["Keep screen on"].exists)
        XCTAssertTrue(app.switches["Night light"].exists)
        // Each option opens its own page of diagram cards.
        mode.tap()
        for label in ["Automatic", "Paged", "Vertical", "Webtoon"] {
            XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 5), label)
        }
        XCTAssertTrue(app.buttons["Automatic"].isSelected)
        snap("20b-settings-mode")
        app.buttons["Webtoon"].tap()
        XCTAssertTrue(app.buttons["Webtoon"].isSelected)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertEqual(app.buttons["Mode"].value as? String, "Webtoon")

        // Picking a direction makes the default paged in that direction.
        app.buttons["Direction"].tap()
        XCTAssertTrue(app.buttons["Left to right"].waitForExistence(timeout: 5))
        app.buttons["Left to right"].tap()
        XCTAssertTrue(app.buttons["Left to right"].isSelected)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertEqual(app.buttons["Mode"].value as? String, "Paged")
        XCTAssertEqual(app.buttons["Direction"].value as? String, "Left to right")

        // Leaving Paged and coming back keeps the direction.
        app.buttons["Mode"].tap()
        XCTAssertTrue(app.buttons["Webtoon"].waitForExistence(timeout: 5))
        app.buttons["Webtoon"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Mode"].waitForExistence(timeout: 5))
        app.buttons["Mode"].tap()
        XCTAssertTrue(app.buttons["Paged"].waitForExistence(timeout: 5))
        app.buttons["Paged"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Mode"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["Mode"].value as? String, "Paged")
        XCTAssertEqual(app.buttons["Direction"].value as? String, "Left to right")

        app.buttons["Tap zones"].tap()
        for label in ["Left and right", "L-shape", "Off"] {
            XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 5), label)
        }
        snap("20c-settings-tap-zones")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons["Scale"].tap()
        XCTAssertTrue(app.buttons["Fit width"].waitForExistence(timeout: 5))
        app.buttons["Fit width"].tap()
        XCTAssertTrue(app.buttons["Fit width"].isSelected)
        app.navigationBars.buttons.element(boundBy: 0).tap()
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
