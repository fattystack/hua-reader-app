import Foundation
import Testing
@testable import ReaderCore

@Suite struct SavedSeriesTests {
    @Test func chapterText() {
        #expect(ChapterProgress.text(read: 12, of: 48) == "Ch. 12 of 48")
        #expect(ChapterProgress.text(read: 12, of: 0) == "Ch. 12")
        #expect(ChapterProgress.text(read: 0, of: 48) == "48 chapters")
        #expect(ChapterProgress.text(read: 0, of: 1) == "1 chapter")
        #expect(ChapterProgress.text(read: 0, of: 0) == nil)
    }

    @Test func chapterNumberIsOneBased() {
        #expect(ChapterProgress.number(of: "b", in: ["a", "b", "c"]) == 2)
        #expect(ChapterProgress.number(of: "z", in: ["a"]) == 0)
    }

    @Test func categoryFilterIncludesItemsByCategory() {
        #expect(CategoryFilter.all.includes(categoryID: nil))
        #expect(CategoryFilter.all.includes(categoryID: "a"))
        #expect(CategoryFilter.uncategorized.includes(categoryID: nil))
        #expect(!CategoryFilter.uncategorized.includes(categoryID: "a"))
        #expect(CategoryFilter.category("a").includes(categoryID: "a"))
        #expect(!CategoryFilter.category("a").includes(categoryID: "b"))
        #expect(!CategoryFilter.category("a").includes(categoryID: nil))
    }

    @Test func historyInterleavesStreamedSeriesWithComics() {
        func item(_ id: String, _ read: TimeInterval?) -> LibraryItem {
            LibraryItem(id: id, title: id, addedAt: .distantPast, lastReadAt: read.map(Date.init(timeIntervalSince1970:)), categoryID: nil)
        }
        let merged = LibraryOrganizer.recentlyRead([item("comic", 10), item("series:s", 30), item("unread", nil), item("old", 20)])
        #expect(merged.map(\.id) == ["series:s", "old", "comic"])
    }

    @Test func backupKeepsSavedSeriesAndOldBackupsStillDecode() throws {
        let server = UUID().uuidString.lowercased()
        let saved = BackupSavedSeries(
            serverID: server, seriesID: "s1", title: "Series", thumbnailURL: nil, addedAt: Date(timeIntervalSince1970: 5),
            inLibrary: true, lastChapter: 2, chapterCount: 9
        )
        let backup = Backup(createdAt: Date(timeIntervalSince1970: 1), categories: [], comics: [], settings: BackupSettings(), savedSeries: [saved])
        let back = try Backup.decode(backup.encode())
        #expect(back.savedSeries?.first?.serverID == server.uppercased())
        let old = try JSONSerialization.data(withJSONObject: [
            "version": 1, "createdAt": "2020-01-01T00:00:00Z", "categories": [], "comics": [], "settings": [String: String](),
        ])
        #expect(try Backup.decode(old).savedSeries == nil)
    }
}
