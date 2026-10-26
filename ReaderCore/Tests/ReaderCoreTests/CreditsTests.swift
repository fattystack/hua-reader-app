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

    func testDependenciesMatchTheResolvedPackage() throws {
        let root = try repoRoot()
        let resolved = try Data(contentsOf: root.appendingPathComponent("ReaderCore/Package.resolved"))
        let pins = try JSONDecoder().decode(ResolvedPins.self, from: resolved).pins
        XCTAssertEqual(pins.map(\.identity), ["zipfoundation"])
        XCTAssertEqual(Credits.dependencies.map(\.name), ["ZIPFoundation"])
        XCTAssertEqual(Credits.dependencies.map(\.version), pins.map { $0.state.version })
        XCTAssertEqual(Credits.dependencies.map(\.license), ["MIT"])
        for dependency in Credits.dependencies {
            XCTAssertTrue(dependency.url.hasPrefix("https://"))
        }

        let manifest = try String(contentsOf: root.appendingPathComponent("ReaderCore/Package.swift"), encoding: .utf8)
        XCTAssertTrue(manifest.contains("weichsel/ZIPFoundation"))
        XCTAssertTrue(manifest.contains("0.9.20"))

        let license = try zipFoundationLicense()
        XCTAssertTrue(license.contains("MIT License"))
        XCTAssertTrue(license.contains("Thomas Zoechling"))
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

private struct ResolvedPins: Decodable {
    struct Pin: Decodable {
        struct State: Decodable {
            var version: String
        }
        var identity: String
        var state: State
    }
    var pins: [Pin]
}
