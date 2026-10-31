import XCTest

/// Flips the Settings appearance picker through Light, Dark and System and checks the whole app follows, live.
@MainActor
final class AppearanceTests: ReaderUITestCase {
    private let fixtures = ["-UITestOPDSFixture", "-UITestSeedUpdates", "-UITestFree"]

    override func setUpWithError() throws {
        try super.setUpWithError()
        let original = XCUIDevice.shared.appearance
        addTeardownBlock { XCUIDevice.shared.appearance = original == .unspecified ? .light : original }
        XCUIDevice.shared.appearance = .light
    }

    func testPickerSwitchesWholeAppAndSystemFollowsDevice() {
        launch(.seededWithHistory, extraArguments: fixtures)
        openAppearance()
        for mode in ["Light", "Dark", "System"] {
            pick(mode)
            expectDark(mode == "Dark", "\(mode) in Settings")
            snap("\(mode.lowercased())-settings")
            walkTabs(prefix: mode.lowercased(), dark: mode == "Dark")
            tab("More").tap()
        }
        // System follows the device without a relaunch.
        XCUIDevice.shared.appearance = .dark
        expectDark(true, "System with the device in Dark")
        XCUIDevice.shared.appearance = .light
        expectDark(false, "System with the device back in Light")
    }

    func testOpenSheetFollowsAppearance() {
        launch(.seededWithHistory, extraArguments: fixtures)
        openAppearance()
        openAbout()
        app.buttons["Reader Pro, Free"].tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5))
        expectDark(false, "Sheet with the device in Light")
        XCUIDevice.shared.appearance = .dark // System: the open sheet follows the device live
        expectDark(true, "Sheet with the device in Dark")
        app.buttons["Close"].tap()

        tab("More").tap()
        openAppearance()
        pick("Light") // an explicit pick wins over the device, including inside a sheet
        tab("More").tap()
        openAbout()
        app.buttons["Reader Pro, Free"].tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5))
        expectDark(false, "Sheet pinned to Light on a Dark device")
    }

    private func openAppearance() {
        tab("More").tap()
        app.buttons["Appearance"].tap()
        XCTAssertTrue(app.buttons["Light"].waitForExistence(timeout: 5))
    }

    private func openAbout() {
        tab("More").tap()
        app.buttons["Advanced"].tap()
        app.staticTexts["About"].tap()
        XCTAssertTrue(app.buttons["Reader Pro, Free"].waitForExistence(timeout: 5))
    }

    private func pick(_ mode: String) {
        let row = app.buttons[mode].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Appearance row \(mode)")
        row.tap()
    }

    private func walkTabs(prefix: String, dark: Bool) {
        tab("Library").tap()
        XCTAssertTrue(comicCard("Sample Manga").waitForExistence(timeout: 5))
        expectDark(dark, "Library")
        snap("\(prefix)-library")
        openUpdates()
        expectDark(dark, "Updates")
        snap("\(prefix)-updates")
        closeUpdates()
        openHistory()
        expectDark(dark, "History")
        snap("\(prefix)-history")
        closeUpdates()
        tab("Browse").tap()
        app.buttons["Fixture Komga, komga.test"].tap()
        app.buttons["Fixture Manga"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fixture Series'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Fixture Volume 1, Unread"].waitForExistence(timeout: 10))
        expectDark(dark, "Series page")
        snap("\(prefix)-series")
        for _ in 0..<3 { app.navigationBars.buttons.firstMatch.tap() }
        expectDark(dark, "Browse")
        snap("\(prefix)-browse")
    }

    /// The page background at the left edge is bright in Light and dark in Dark. Polls while the switch animates.
    private func expectDark(_ dark: Bool, _ screen: String, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(5)
        var current = isDark()
        while current != dark, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.3)
            current = isDark()
        }
        XCTAssertEqual(current, dark, "\(screen) should be \(dark ? "dark" : "light")", file: file, line: line)
        Thread.sleep(forTimeInterval: 0.7) // let the cross-fade settle before a screenshot
    }

    private func isDark() -> Bool {
        guard let image = XCUIScreen.main.screenshot().image.cgImage,
              let strip = image.cropping(to: CGRect(x: 0, y: image.height / 2 - 40, width: 6, height: 80))
        else {
            XCTFail("Could not read the screenshot")
            return false
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            context?.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return (Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / 3 < 128
    }
}
