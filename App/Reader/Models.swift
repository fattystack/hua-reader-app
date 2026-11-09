import Foundation
import ReaderCore
import os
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
    /// "onHold" when this file's series is On Hold. Empty means the status follows chapter progress.
    var seriesStatusRaw: String = ""
    /// "novel" for an EPUB read as text. Empty (every record from before novels) means manga. Defaulted so stores migrate.
    var contentTypeRaw: String = ""
    /// A novel's position inside its last chapter, 0...1; `lastPage` is the chapter index. Unused by manga.
    var lastProgression: Double = 0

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

    var contentType: ContentType {
        get { ContentType(stored: contentTypeRaw) }
        set { contentTypeRaw = newValue.stored }
    }

    var isNovel: Bool { contentType == .novel }

    /// A novel's chapter and how far through it; `pageCount` is the chapter count.
    var novelLocation: NovelLocation {
        get { NovelLocation(chapter: lastPage, progression: lastProgression).clamped(chapterCount: pageCount) }
        set {
            lastPage = newValue.chapter
            lastProgression = newValue.progression
        }
    }

    var progress: ReadingProgress {
        if isNovel {
            return NovelProgress.reading(location: novelLocation, chapterCount: pageCount, hasBeenRead: lastReadAt != nil)
        }
        return ReadingProgress.make(lastPage: lastPage, pageCount: pageCount, hasBeenRead: lastReadAt != nil)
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

/// A new chapter found by the background or pull-to-refresh check; listed on the Updates page.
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
    /// The chapter's id on its server (a Komga book id or an OPDS entry id), so the row can open that chapter.
    /// Nil on records written before this field existed; those open the feed or server instead.
    var chapterID: String?
    /// When the user opened or marked the chapter read from the Updates list. Nil shows the row as unread.
    var readAt: Date?

    var isRead: Bool { readAt != nil }

    init(_ chapter: WatchedChapter, serverName: String, foundAt: Date = .now) {
        self.key = chapter.key
        self.chapterID = chapter.id
        self.serverID = chapter.serverID
        self.serverName = serverName
        self.seriesTitle = chapter.seriesTitle
        self.chapterTitle = chapter.title
        self.foundAt = foundAt
        self.thumbnailURL = chapter.thumbnail?.absoluteString
        self.linkURL = chapter.link?.absoluteString
    }
}

/// A series kept on a server without downloading it. Streamed chapters also land here (inLibrary false) so History can list them.
@Model
final class SavedSeries {
    var serverID: UUID?
    /// The Komga series id, or the catalog feed address for OPDS and Kavita.
    var seriesID: String = ""
    var title: String = ""
    var thumbnailURL: String?
    var addedAt: Date = Date.now
    var inLibrary: Bool = false
    /// 1-based position of the last chapter opened in the server's list; 0 when unknown.
    var lastChapter: Int = 0
    var chapterCount: Int = 0
    var lastChapterTitle: String?
    var lastPage: Int = 0
    var lastReadAt: Date?
    var hiddenFromHistoryAt: Date?
    /// Kept so the Library search finds the series by a title that is hidden on its page.
    var alternativeTitles: [String] = []
    /// Set for a series from an installed extension (serverID is nil then, seriesID is its URL); nil for Komga, OPDS and Kavita.
    var externalPkg: String?
    /// The source inside the package.
    var externalSource: Int = 0
    /// The series as the source gave it, memo included: later calls to the source need it back verbatim.
    var externalSeries: Data?
    /// CategoryRecord.id of the Library category; nil when uncategorised.
    var categoryID: String?
    /// "onHold" when the reader marked the series On Hold. Empty means the status follows chapter progress.
    var statusRaw: String = ""
    /// "novel" when the server lists this series as text books. Empty means manga.
    var contentTypeRaw: String = ""
    /// How far into `lastChapter` the reader got, 0...1: a novel read from a plugin, or an extension series (1 once its
    /// last page was reached). Unused otherwise.
    var lastProgression: Double = 0
    /// An extension series' read chapters, by chapter URL, sorted (`ChapterReadLog.storedRead`). Each chapter is read on
    /// its own: reading one never marks the ones before it. Defaulted so stores migrate.
    var readChapterIDs: [String] = []
    /// An extension series' chapters opened and not finished, with the page and page count each was left on
    /// (`ChapterReadLog.storedPages`). Kept apart from `readChapterIDs` so a page turn does not rewrite the read list.
    var chapterPagesData: Data?
    /// The chapter count from before a refresh added chapters, for the pink badge on the Library cover; nil once the
    /// series page or its reader has shown them (`NewChapters`). Optional so stores migrate with every series caught up.
    var newChaptersBaseline: Int?

    init(serverID: UUID, seriesID: String, title: String, thumbnailURL: String?) {
        self.serverID = serverID
        self.seriesID = seriesID
        self.title = title
        self.thumbnailURL = thumbnailURL
        self.addedAt = .now
    }

    var progressText: String? { ChapterProgress.text(read: lastChapter, of: chapterCount) }

    /// A chapter count found with nobody looking (the Library refresh, the Updates check). Chapters it adds to a
    /// caught-up series are new until the series page or its reader shows them. Pages and readers set `chapterCount`
    /// themselves and call `markChaptersSeen`.
    func setRefreshedChapterCount(_ count: Int) {
        guard count > 0, count != chapterCount else { return }
        let baseline = NewChapters.baseline(newChaptersBaseline, refreshedFrom: chapterCount, to: count)
        if baseline != newChaptersBaseline { newChaptersBaseline = baseline }
        chapterCount = count
    }

    /// The series page or its reader is showing the chapters: none of them is new any more. Returns whether it changed,
    /// so a caller that saves by hand only saves for it.
    @discardableResult
    func markChaptersSeen() -> Bool {
        guard newChaptersBaseline != nil else { return false }
        newChaptersBaseline = nil
        return true
    }

    var contentType: ContentType {
        get { ContentType(stored: contentTypeRaw) }
        set { contentTypeRaw = newValue.stored }
    }

    static func find(_ context: ModelContext, server: UUID, series: String) -> SavedSeries? {
        let all = (try? context.fetch(FetchDescriptor<SavedSeries>(predicate: #Predicate { $0.seriesID == series }))) ?? []
        return all.first { $0.serverID == server }
    }

    /// Puts a Komga or Kavita series in the Library, or brings back the entry reading left outside it; nothing is
    /// downloaded. The series page's bookmark and its downloads both add through here.
    @discardableResult
    static func addServerSeries(
        _ context: ModelContext, server: UUID, series: String, title: String, thumbnail: String?,
        chapterCount: Int, alternativeTitles: [String] = []
    ) -> SavedSeries {
        let entry = find(context, server: server, series: series) ?? {
            let new = SavedSeries(serverID: server, seriesID: series, title: title, thumbnailURL: thumbnail)
            new.chapterCount = chapterCount
            new.alternativeTitles = alternativeTitles
            context.insert(new)
            return new
        }()
        if !entry.inLibrary { entry.addedAt = .now }
        entry.inLibrary = true
        try? context.save()
        return entry
    }

    /// Notes a chapter being read; skipped in incognito like every other reading record.
    static func recordRead(
        _ context: ModelContext, server: UUID, series: String, title: String, thumbnail: String?,
        chapter: String, number: Int, count: Int, page: Int
    ) {
        guard Privacy.recordsProgress else { return }
        let entry = find(context, server: server, series: series) ?? {
            let new = SavedSeries(serverID: server, seriesID: series, title: title, thumbnailURL: thumbnail)
            context.insert(new)
            return new
        }()
        if number > 0 { entry.lastChapter = number }
        if count > 0 { entry.chapterCount = count }
        entry.markChaptersSeen()
        entry.lastChapterTitle = chapter
        entry.lastPage = page
        entry.lastReadAt = .now
        try? context.save()
    }
}

/// A third-party source repository the user added. Only its identity is stored; the source list is fetched when needed.
@Model
final class ExternalRepoRecord {
    var url: String = ""
    var name: String = ""
    var website: String = ""
    /// The signing key shown when the repository was added; later refreshes never replace it.
    var fingerprint: String = ""
    /// The index now reports a different key; installs and updates stop until the repository is re-added.
    var signingKeyChanged: Bool = false
    var addedAt: Date = Date.now
    var lastRefreshedAt: Date?
    var sourceCount: Int = 0
    var adultSourceCount: Int = 0
    /// "lnreader" for a list of novel plugins (plugins.min.json). Empty, as every record from before novels has,
    /// for an extension repository. Defaulted so stores migrate.
    var kindRaw: String = ""

    static let novelPluginsKind = "lnreader"

    var isNovelPlugins: Bool { kindRaw == Self.novelPluginsKind }

    /// The repository added under `url`, of the kind asked for, if it is still there. Fetched again after a wait, so
    /// work that outlasts a removal never writes to the removed record.
    @MainActor
    static func added(_ url: String, novelPlugins: Bool, in context: ModelContext) -> ExternalRepoRecord? {
        let descriptor = FetchDescriptor<ExternalRepoRecord>(predicate: #Predicate { $0.url == url })
        return ((try? context.fetch(descriptor)) ?? []).first { $0.isNovelPlugins == novelPlugins }
    }

    init(repo: ExternalRepo) {
        url = repo.url.absoluteString
        apply(repo)
    }

    /// A novel plugin repository. It has no signing key: plugins are scripts that run in the app's sandboxed runtime.
    init(novelPlugins url: URL, items: [NovelPluginItem]) {
        self.url = url.absoluteString
        kindRaw = Self.novelPluginsKind
        name = NovelPluginRepo.name(for: url)
        apply(novelPlugins: items)
    }

    init(backup: BackupExternalRepo) {
        url = backup.url
        name = backup.name
        website = backup.website
        fingerprint = backup.fingerprint
        addedAt = backup.addedAt
        kindRaw = backup.kind ?? ""
    }

    func apply(novelPlugins items: [NovelPluginItem]) {
        sourceCount = items.count
        adultSourceCount = 0
        lastRefreshedAt = .now
    }

    func apply(_ repo: ExternalRepo) {
        name = repo.name
        website = repo.website
        if fingerprint.isEmpty { fingerprint = repo.fingerprint }
        signingKeyChanged = InstalledExtensionRecord.normalised(fingerprint) != InstalledExtensionRecord.normalised(repo.fingerprint)
        sourceCount = repo.sourceCount(includeNSFW: true)
        adultSourceCount = sourceCount - repo.sourceCount(includeNSFW: false)
        lastRefreshedAt = .now
    }

    func sourceCount(showAdult: Bool) -> Int { showAdult ? sourceCount : sourceCount - adultSourceCount }
}

/// A novel plugin (LNReader format) installed from a repository. Its script lives in
/// Application Support/NovelPlugins/<id>/index.js. Kept in the local-only store, like installed extensions.
@Model
final class InstalledNovelPluginRecord {
    var pluginID: String = ""
    var name: String = ""
    var site: String = ""
    var lang: String = ""
    var version: String = ""
    var repoURL: String = ""
    var iconURL: String = ""
    var installedAt: Date = Date.now
    /// Newer version the repository listed at the last check; "" when up to date.
    var updateVersion: String = ""

    init(pluginID: String) { self.pluginID = pluginID }

    var hasUpdate: Bool { !updateVersion.isEmpty && NovelPluginRepo.isNewer(updateVersion, than: version) }

    /// False after a device restore: the store comes back but the script is excluded from backups.
    var hasFile: Bool { InstalledFileCheck.exists(NovelPlugins.codeURL(pluginID).path) }

    func apply(_ item: NovelPluginItem, repoURL: String) {
        name = item.name
        site = item.site
        lang = item.language
        version = item.version
        self.repoURL = repoURL
        iconURL = item.iconUrl
        installedAt = .now
        updateVersion = ""
    }
}

/// A source package whose APK was downloaded and verified. Its files live in Application Support/ExternalSources/<pkg>.
/// Kept in the local-only store, since the APK never leaves this device.
@Model
final class InstalledExtensionRecord {
    var pkg: String = ""
    var name: String = ""
    var versionCode: Int = 0
    var versionName: String = ""
    var repoURL: String = ""
    /// The signing-key fingerprint the package was verified against; "" for installs before this was recorded.
    var fingerprint: String = ""
    var lang: String = ""
    var nsfw: Bool = false
    /// The index rated the package mixed (some adult titles); tagged "Some 18+".
    var mixedContent: Bool = false
    var sourceCount: Int = 0
    /// Icon link from the repository at install; "" for installs before this was recorded.
    var iconURL: String = ""
    var installedAt: Date = Date.now
    /// Newer version seen in the repository at the last check; 0 when up to date.
    var updateVersionCode: Int = 0
    var updateVersionName: String = ""

    init(pkg: String) { self.pkg = pkg }

    var hasUpdate: Bool { updateVersionCode > versionCode }

    /// The repository and key it came from (a record from before fingerprints were stored matches on repository alone).
    func isFrom(repoURL: String, fingerprint: String) -> Bool {
        self.repoURL == repoURL && (self.fingerprint.isEmpty || self.fingerprint == Self.normalised(fingerprint))
    }

    static func normalised(_ fingerprint: String) -> String { fingerprint.filter(\.isHexDigit).lowercased() }

    /// False after a device restore: the store comes back but the APK is excluded from backups.
    var hasFile: Bool {
        InstalledFileCheck.exists(ExternalSources.root.appending(path: "\(pkg)/\(pkg).apk").path)
    }

    func apply(_ source: ExternalSource, repoURL: String, fingerprint: String) {
        name = source.name
        versionCode = source.versionCode
        versionName = source.versionName
        self.repoURL = repoURL
        self.fingerprint = Self.normalised(fingerprint)
        lang = source.languageLabel
        nsfw = source.nsfw
        mixedContent = source.mixedContent
        sourceCount = source.sourceCount
        iconURL = URL(string: repoURL).map { source.iconLink(repoIndex: $0).absoluteString } ?? ""
        installedAt = .now
        updateVersionCode = 0
        updateVersionName = ""
    }
}

/// Whether an installed source's file is on disk, remembered for a few seconds. The Library and History ask for every
/// online series on each redraw (a file system call each, thousands per redraw on a big library); the answer only
/// changes on install, uninstall or a device restore.
enum InstalledFileCheck {
    private static let answers = OSAllocatedUnfairLock(initialState: [String: (exists: Bool, at: ContinuousClock.Instant)]())
    private static let lifetime: Duration = .seconds(5)

    static func exists(_ path: String) -> Bool {
        let now = ContinuousClock.now
        if let known = answers.withLock({ $0[path] }), now - known.at < lifetime { return known.exists }
        let exists = FileManager.default.fileExists(atPath: path)
        answers.withLock { $0[path] = (exists, now) }
        return exists
    }

    /// Call after installing or removing a source file, so the next check sees it at once.
    static func forget() { answers.withLock { $0.removeAll() } }
}
