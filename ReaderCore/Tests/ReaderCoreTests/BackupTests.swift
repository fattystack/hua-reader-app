import Foundation
import Testing
@testable import ReaderCore

@Suite struct BackupTests {
    private let id = UUID().uuidString

    private func sample() -> Backup {
        let comic = BackupComic(
            id: id, title: "Sample", pageCount: 8, coverFileName: "cover.jpg", sourceRaw: "images",
            addedAt: Date(timeIntervalSince1970: 1000), lastReadAt: Date(timeIntervalSince1970: 2000),
            lastPage: 3, modeRaw: "rtl", categoryID: nil, bookmarks: [1, 4]
        )
        return Backup(
            createdAt: Date(timeIntervalSince1970: 3000), categories: [],
            comics: [comic], settings: BackupSettings(appearance: "dark", hapticsEnabled: false)
        )
    }

    private func temp() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func archiveRoundTrip() throws {
        let dir = try temp()
        let cover = dir.appendingPathComponent("cover.jpg")
        try Data([1, 2, 3]).write(to: cover)
        let file = dir.appendingPathComponent("b.mangobk")
        try BackupArchive.write(sample(), covers: [id: cover], to: file)

        let out = dir.appendingPathComponent("out")
        let read = try BackupArchive.read(from: file, coversInto: out)
        #expect(read == sample())
        #expect(try Data(contentsOf: out.appendingPathComponent(id)) == Data([1, 2, 3]))
    }

    @Test func rejectsBadVersionAndUnsafeNames() throws {
        var future = sample()
        future.version = 2
        #expect(throws: BackupError.unsupportedVersion(2)) { try Backup.decode(future.encode()) }

        var unsafe = sample()
        unsafe.comics[0].coverFileName = "../x.jpg"
        #expect(throws: BackupError.invalid) { try Backup.decode(unsafe.encode()) }

        var badID = sample()
        badID.comics[0].id = "../etc"
        #expect(throws: BackupError.invalid) { try Backup.decode(badID.encode()) }
        #expect(throws: BackupError.invalid) { try Backup.decode(Data("nope".utf8)) }
    }

    @Test func rejectsDuplicateCategoryIDs() throws {
        let cat = UUID().uuidString
        var b = sample()
        b.categories = [BackupCategory(id: cat, name: "A", createdAt: .now), BackupCategory(id: cat, name: "B", createdAt: .now)]
        #expect(throws: BackupError.invalid) { try Backup.decode(b.encode()) }
        // Same id differing only by case is also a duplicate.
        b.categories[1].id = cat.lowercased()
        #expect(throws: BackupError.invalid) { try Backup.decode(b.encode()) }
    }

    @Test func normalisesIDCase() throws {
        var b = sample()
        let cat = UUID().uuidString
        b.categories = [BackupCategory(id: cat.lowercased(), name: "A", createdAt: .now)]
        b.comics[0].id = id.lowercased()
        b.comics[0].categoryID = cat.lowercased()
        let read = try Backup.decode(b.encode())
        #expect(read.comics[0].id == id)
        #expect(read.comics[0].categoryID == cat)
        #expect(read.categories[0].id == cat)
        // Upper- and lowercase forms of one comic collide.
        var dup = sample()
        dup.comics.append(dup.comics[0])
        dup.comics[1].id = id.lowercased()
        #expect(throws: BackupError.invalid) { try Backup.decode(dup.encode()) }
    }

    @Test func totalCapCountsRealBytesAndIgnoresRepeats() throws {
        let dir = try temp()
        let cover = dir.appendingPathComponent("cover.jpg")
        try Data(repeating: 0, count: 4096).write(to: cover)
        let file = dir.appendingPathComponent("b.mangobk")
        try BackupArchive.write(sample(), covers: [id: cover], to: file)
        // Real bytes (4096) exceed a total cap of 1000 even though the header-size path is skipped.
        #expect(throws: BackupError.tooLarge) {
            try BackupArchive.read(from: file, coversInto: dir.appendingPathComponent("o1"), maxTotalBytes: 1000)
        }
        _ = try BackupArchive.read(from: file, coversInto: dir.appendingPathComponent("o2"), maxTotalBytes: 5000)
    }

    @Test func mergeKeepsNewerProgress() {
        let comic = sample().comics[0]
        let older = Date(timeIntervalSince1970: 1)
        let newer = Date(timeIntervalSince1970: 9999)
        #expect(Backup.action(for: comic, existingLastReadAt: nil, hasPageFiles: false) == .skip)
        #expect(Backup.action(for: comic, existingLastReadAt: .none, hasPageFiles: true) == .create)
        #expect(Backup.action(for: comic, existingLastReadAt: .some(nil), hasPageFiles: true) == .updateProgress)
        #expect(Backup.action(for: comic, existingLastReadAt: .some(older), hasPageFiles: true) == .updateProgress)
        #expect(Backup.action(for: comic, existingLastReadAt: .some(newer), hasPageFiles: true) == .keep)
    }

    @Test func fileNameIsTheDayThenANumber() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: 1_793_880_000) // 2026-11-05 12:00 UTC
        #expect(BackupArchive.fileName(for: date, calendar: calendar) { _ in false } == "Reader 2026-11-05.mangobk")
        let taken: Set = ["Reader 2026-11-05.mangobk", "Reader 2026-11-05 2.mangobk"]
        #expect(BackupArchive.fileName(for: date, calendar: calendar) { taken.contains($0) } == "Reader 2026-11-05 3.mangobk")
        let export = BackupArchive.fileName(for: date, prefix: "Reader for LNReader", fileExtension: "zip", calendar: calendar) { _ in false }
        #expect(export == "Reader for LNReader 2026-11-05.zip")
        // The default is Gregorian in the local time zone, so the year is 2026 on either side of midnight UTC.
        #expect(BackupArchive.fileName(for: date) { _ in false }.hasPrefix("Reader 2026-11-0"))
    }
}
