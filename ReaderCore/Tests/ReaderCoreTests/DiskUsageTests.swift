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

    func testDefaultReadingModePreference() {
        let tall = [PixelSize(width: 100, height: 1000)]
        XCTAssertEqual(ReadingMode.forNewImport(preference: nil, pages: tall), .vertical)
        XCTAssertEqual(ReadingMode.forNewImport(preference: "auto", pages: tall), .vertical)
        XCTAssertEqual(ReadingMode.forNewImport(preference: "ltr", pages: tall), .ltr)
    }
}
