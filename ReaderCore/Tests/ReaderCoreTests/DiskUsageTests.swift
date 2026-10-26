import Foundation
import XCTest
@testable import ReaderCore

final class DiskUsageTests: XCTestCase {
    func testSumsNestedFilesAndMissingPathIsZero() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sub = dir.appendingPathComponent("a")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(count: 5000).write(to: dir.appendingPathComponent("x"))
        try Data(count: 5000).write(to: sub.appendingPathComponent("y"))
        XCTAssertGreaterThanOrEqual(DiskUsage.bytes(at: dir), 10_000)
        XCTAssertEqual(DiskUsage.bytes(at: dir.appendingPathComponent("nope")), 0)
    }

    func testWalkStopsOnceLimitIsPassed() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for index in 0..<20 { try Data(count: 8192).write(to: dir.appendingPathComponent("f\(index)")) }
        let capped = DiskUsage.bytes(at: dir, stoppingAbove: 10_000)
        XCTAssertGreaterThan(capped, 10_000)
        XCTAssertLessThan(capped, DiskUsage.bytes(at: dir))
    }

    func testDefaultReadingModePreference() {
        let tall = [PixelSize(width: 100, height: 1000)]
        XCTAssertEqual(ReadingMode.forNewImport(preference: nil, pages: tall), .vertical)
        XCTAssertEqual(ReadingMode.forNewImport(preference: "auto", pages: tall), .vertical)
        XCTAssertEqual(ReadingMode.forNewImport(preference: "ltr", pages: tall), .ltr)
    }
}
