import Foundation
import XCTest
@testable import ReaderCore

final class CreditsTests: XCTestCase {
    func testInspirationsAreApacheAndNotCopied() {
        XCTAssertEqual(Credits.inspirations.map(\.name), ["Mihon", "Komikku"])
        for project in Credits.inspirations {
            XCTAssertEqual(project.license, "Apache-2.0")
            XCTAssertTrue(project.url.hasPrefix("https://github.com/"))
        }
        XCTAssertEqual(Credits.inspirations.map { $0.copyright.count }, [2, 1])
        XCTAssertTrue(Credits.inspirations[0].copyright.contains("Copyright © 2024 Mihon Open Source Project"))
        XCTAssertTrue(Credits.inspirations[1].copyright.contains("Copyright 2015 Javier Tomás"))
        XCTAssertTrue(Credits.apacheNotice.contains("Apache License, Version 2.0"))
        XCTAssertTrue(Credits.noCodeStatement.contains("No code"))
        XCTAssertFalse(Credits.noCodeStatement.contains("React Native"))
    }

    func testDependenciesMatchThePackageManifest() throws {
        let root = try repoRoot()
        XCTAssertEqual(Credits.dependencies.map(\.name), ["ZIPFoundation"])
        XCTAssertEqual(Credits.dependencies.map(\.license), ["MIT"])
        for dependency in Credits.dependencies {
            XCTAssertTrue(dependency.url.hasPrefix("https://"))
        }

        let manifest = try String(contentsOf: root.appendingPathComponent("ReaderCore/Package.swift"), encoding: .utf8)
        // The manifest pins exact versions; SwiftPM on the CI runner sometimes deletes Package.resolved mid-run.
        XCTAssertTrue(manifest.contains("weichsel/ZIPFoundation"))
        for dependency in Credits.dependencies {
            XCTAssertTrue(manifest.contains("exact: \"\(dependency.version)\""), dependency.name)
        }

        let license = try zipFoundationLicense()
        XCTAssertTrue(license.contains("MIT License"))
        XCTAssertTrue(license.contains("Thomas Zoechling"))
    }

    func testNativeLibraryIsCreditedWithItsLicense() throws {
        let root = try repoRoot()
        XCTAssertEqual(Credits.nativeLibraries.map(\.name), ["dexvm"])
        XCTAssertEqual(Credits.nativeLibraries.map(\.license), ["Apache-2.0"])
        let license = try String(contentsOf: root.appendingPathComponent("Licenses/dexvm-LICENSE.txt"), encoding: .utf8)
        XCTAssertTrue(license.contains("Apache License"))
        let script = try String(contentsOf: root.appendingPathComponent("ExternalSources/build-xcframework.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("REV=38d3438d7e36b5c2c17414029fd36b2d717eefcb"), "credited commit must be the pinned one")
        for name in ["CREDITS.md", "NOTICE"] {
            let text = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            XCTAssertTrue(text.contains("dexvm"), name)
            XCTAssertTrue(text.contains("38d3438d7e36b5c2c17414029fd36b2d717eefcb"), name)
        }
    }

    func testNovelRuntimeLibrariesMatchItsPackageAndLicenseFile() throws {
        let root = try repoRoot()
        XCTAssertEqual(Credits.scriptLibraries.map(\.name), ["cheerio", "htmlparser2", "dayjs", "@noble/ciphers", "protobufjs"])
        let package = try String(contentsOf: root.appendingPathComponent("App/NovelPluginRuntime/package.json"), encoding: .utf8)
        let licenses = try String(contentsOf: root.appendingPathComponent("Licenses/novel-runtime-LICENSES.txt"), encoding: .utf8)
        for library in Credits.scriptLibraries {
            XCTAssertTrue(package.contains("\"\(library.name)\": \"\(library.version)\""), library.name)
            XCTAssertTrue(licenses.contains("\(library.name) \(library.version) (\(library.license))"), library.name)
            XCTAssertTrue(library.url.hasPrefix("https://github.com/"), library.name)
        }
        for name in ["CREDITS.md", "NOTICE"] {
            let text = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            XCTAssertTrue(text.contains("novel-runtime-LICENSES.txt"), name)
        }
    }

    func testCreditDocumentsMentionBothProjectsAndTheSwiftDependency() throws {
        let root = try repoRoot()
        for name in ["CREDITS.md", "NOTICE"] {
            let text = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            XCTAssertTrue(text.contains("Mihon"))
            XCTAssertTrue(text.contains("Komikku"))
            XCTAssertTrue(text.contains("Apache"))
            XCTAssertTrue(text.contains("ZIPFoundation"))
            XCTAssertFalse(text.contains("react-native"))
            XCTAssertFalse(text.contains("fflate"))
        }
    }

    private func repoRoot() throws -> URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<8 {
            url.deleteLastPathComponent()
            let credits = url.appendingPathComponent("CREDITS.md")
            let package = url.appendingPathComponent("ReaderCore/Package.swift")
            if FileManager.default.fileExists(atPath: credits.path),
               FileManager.default.fileExists(atPath: package.path) {
                return url
            }
        }
        XCTFail("Could not find the repo root from \(#filePath)")
        throw CocoaError(.fileNoSuchFile)
    }

    private func zipFoundationLicense() throws -> String {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<8 {
            url.deleteLastPathComponent()
            let checkouts = url.appendingPathComponent(".build/checkouts")
            guard let folders = try? FileManager.default.contentsOfDirectory(
                at: checkouts,
                includingPropertiesForKeys: nil
            ) else { continue }
            if let match = folders.first(where: { $0.lastPathComponent.lowercased().contains("zipfoundation") }) {
                return try String(contentsOf: match.appendingPathComponent("LICENSE"), encoding: .utf8)
            }
        }
        XCTFail("ZIPFoundation checkout not found")
        throw CocoaError(.fileNoSuchFile)
    }
}
