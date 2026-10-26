import Foundation
import ReaderCore
import SwiftData
import SwiftUI

@Model
final class CategoryRecord {
    var id: UUID
    var name: String
    var createdAt: Date
    @Relationship(deleteRule: .nullify, inverse: \ComicRecord.category)
    var comics: [ComicRecord]

    init(name: String) {
        self.id = UUID()
        self.name = name
        self.createdAt = .now
        self.comics = []
    }
}

@Model
final class ComicRecord {
    var id: UUID
    var title: String
    var pageCount: Int
    var coverFileName: String
    var sourceRaw: String
    var addedAt: Date
    var lastReadAt: Date?
    var lastPage: Int
    /// History hides a comic without touching its reading progress; reading it again (newer lastReadAt) brings it back.
    var hiddenFromHistoryAt: Date?
    var modeRaw: String
    var category: CategoryRecord?
    /// The OPDS feed title at download time; nil for files imported by hand.
    var seriesName: String?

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
