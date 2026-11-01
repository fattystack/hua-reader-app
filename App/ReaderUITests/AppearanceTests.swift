import XCTest

/// Flips the Settings appearance picker through Light, Dark and System and checks the whole app follows, live.
/// In Dark every page must be the charcoal page from `Theme`, not iOS's pure black or its grey.
@MainActor
final class AppearanceTests: ReaderUITestCase {
    private let fixtures = ["-UITestOPDSFixture", "-UITestSeedUpdates", "-UITestFree"]
    /// `Theme.background` and `Theme.groupedRow` in Dark.
    private let darkPage: UInt32 = 0x222831
    private let darkRow: UInt32 = 0x2E343D
    /// The Fixture Series cover is a flat UIColor(hue: 0, saturation: 0.5, brightness: 0.9); its accent in Dark keeps it.
    private let fixtureCoverAccent: UInt32 = 0xE67373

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
            if mode == "Dark" {
                // A grouped row sits on the card colour; 24pt in is inside the row and short of its text.
                let row = app.buttons["Dark"].firstMatch
                expectColor(screenColor(CGRect(x: 24, y: row.frame.midY - 1, width: 2, height: 2)), darkRow, "Appearance row")
            }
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
        if dark {
            // The page takes its accent from the cover, so Continue is the cover's coral, not the app's amber.
            let resume = app.buttons.matching(NSPredicate(
                format: "label BEGINSWITH 'Start reading' OR label BEGINSWITH 'Continue' OR label BEGINSWITH 'Read again'"
            )).firstMatch
            XCTAssertTrue(resume.waitForExistence(timeout: 5), "Continue button on the series page")
            let frame = resume.frame
            expectColor(screenColor(CGRect(x: frame.minX + 6, y: frame.midY - 1, width: 2, height: 2)), fixtureCoverAccent,
                        "Continue in the cover's colour", tolerance: 14)
        }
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
        if dark { expectColor(pageColor(), darkPage, "\(screen) page", file: file, line: line) }
    }

    /// The page at the left edge, half way down: the margin every screen leaves.
    private func pageColor() -> (red: Int, green: Int, blue: Int)? {
        screenColor(CGRect(x: 0, y: app.frame.height / 2 - 13, width: 2, height: 26))
    }

    private func isDark() -> Bool {
        guard let color = pageColor() else { return false }
        return (color.red + color.green + color.blue) / 3 < 128
    }

    /// The average colour of `rect`, given in points, on the screen.
    private func screenColor(_ rect: CGRect) -> (red: Int, green: Int, blue: Int)? {
        guard let image = XCUIScreen.main.screenshot().image.cgImage, app.frame.width > 0 else {
            XCTFail("Could not read the screenshot")
            return nil
        }
        let scale = CGFloat(image.width) / app.frame.width
        let pixels = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale).integral
        guard let strip = image.cropping(to: pixels) else {
            XCTFail("Could not crop \(pixels) from the screenshot")
            return nil
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            context?.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    /// Each channel within `tolerance` of `hex`. Pure black (0, 0, 0) and iOS's grey (28, 28, 30) both miss #222831.
    private func expectColor(
        _ color: (red: Int, green: Int, blue: Int)?, _ hex: UInt32, _ what: String, tolerance: Int = 8,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        guard let color else { return }
        let expected = (red: Int(hex >> 16 & 0xFF), green: Int(hex >> 8 & 0xFF), blue: Int(hex & 0xFF))
        let off = max(abs(color.red - expected.red), abs(color.green - expected.green), abs(color.blue - expected.blue))
        XCTAssertLessThanOrEqual(
            off, tolerance, "\(what) should be #\(String(format: "%06X", hex)), got rgb(\(color.red), \(color.green), \(color.blue))",
            file: file, line: line
        )
    }
}
