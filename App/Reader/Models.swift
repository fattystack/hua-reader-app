import Foundation
import ReaderCore
import SwiftData
import SwiftUI

@Model
final class CategoryRecord {
    var id: UUID = UUID()
    var name: String = ""
    var createdAt: Date = Date.now
    /// Optional because CloudKit requires optional relationships.
    @Relationship(deleteRule: .nullify, inverse: \ComicRecord.category)
    var comics: [ComicRecord]? = []

    init(name: String) {
        self.id = UUID()
        self.name = name
        self.createdAt = .now
        self.comics = []
    }
}

@Model
final class ComicRecord {
    var id: UUID = UUID()
    var title: String = ""
    var pageCount: Int = 0
    var coverFileName: String = ""
    var sourceRaw: String = ""
    var addedAt: Date = Date.now
    var lastReadAt: Date?
    var lastPage: Int = 0
    /// History hides a comic without touching its reading progress; reading it again (newer lastReadAt) brings it back.
    var hiddenFromHistoryAt: Date?
    var modeRaw: String = ""
    var category: CategoryRecord?
    /// The OPDS feed title at download time; nil for files imported by hand.
    var seriesName: String?
    /// Bookmarked page indexes, sorted. Defaulted so existing stores migrate.
    var bookmarks: [Int] = []

    init(
        id: UUID,
        title: String,
        pageCount: Int,
        coverFileName: String,
        sourceRaw: String,
        addedAt: Date,
        modeRaw: String
    ) {
        self.id = id
        self.title = title
        self.pageCount = pageCount
        self.coverFileName = coverFileName
        self.sourceRaw = sourceRaw
        self.addedAt = addedAt
        self.lastReadAt = nil
        self.lastPage = 0
        self.modeRaw = modeRaw
        self.category = nil
        self.seriesName = nil
    }

    var mode: ReadingMode {
        get { ReadingMode(rawValue: modeRaw) ?? .rtl }
        set { modeRaw = newValue.rawValue }
    }

    var progress: ReadingProgress {
        ReadingProgress.make(lastPage: lastPage, pageCount: pageCount, hasBeenRead: lastReadAt != nil)
    }

    func libraryItem() -> ReaderCore.LibraryItem {
        ReaderCore.LibraryItem(
            id: id.uuidString,
            title: title,
            addedAt: addedAt,
            lastReadAt: lastReadAt,
            categoryID: category?.id.uuidString,
            source: sourceRaw,
            pagesLeft: lastReadAt == nil ? pageCount : max(0, pageCount - lastPage - 1)
        )
    }
}

enum AppearancePreference: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// A new chapter found by the background or pull-to-refresh check; listed in the Updates tab.
@Model
final class UpdateRecord {
    var key: String = ""
    var serverID: UUID?
    var serverName: String = ""
    var seriesTitle: String = ""
    var chapterTitle: String = ""
    var foundAt: Date = Date.now
    var thumbnailURL: String?
    /// The OPDS sub-catalog that lists the chapter; nil for Komga, which opens at its server.
    var linkURL: String?

    init(_ chapter: WatchedChapter, serverName: String, foundAt: Date = .now) {
        self.key = chapter.key
        self.serverID = chapter.serverID
        self.serverName = serverName
        self.seriesTitle = chapter.seriesTitle
        self.chapterTitle = chapter.title
        self.foundAt = foundAt
        self.thumbnailURL = chapter.thumbnail?.absoluteString
        self.linkURL = chapter.link?.absoluteString
    }
}
