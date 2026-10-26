import Foundation
import Testing
@testable import ReaderCore

@Suite struct BackupTests {
    private let id = UUID().uuidString

    private func sample() -> Backup {
        let comic = BackupComic(
            id: id, title: "Sample", pageCount: 8, coverFileName: "cover.jpg", sourceRaw: "images",
            addedAt: Date(timeIntervalSince1970: 1000), lastReadAt: Date(timeIntervalSince1970: 2000),
            lastPage: 3, modeRaw: "rtl", categoryID: nil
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
        let file = dir.appendingPathComponent("b.mrbackup")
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
}
