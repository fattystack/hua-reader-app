import Foundation

/// Where a library series lives. Filters treat every kind the same way.
public enum LibrarySourceKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case device
    case komga
    case kavita
    case opds
    case external

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .device: "On this iPhone"
        case .komga: "Komga"
        case .kavita: "Kavita"
        case .opds: "OPDS"
        case .external: "External"
        }
    }

    /// A stored source token from the old library filter. File types such as "cbz" are not series sources.
    public init?(legacyToken: String) {
        switch legacyToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "device", "local", "iphone": self = .device
        case "komga": self = .komga
        case "kavita": self = .kavita
        case "opds": self = .opds
        case "external": self = .external
        default: return nil
        }
    }
}

/// Reading status for a series. On Hold is stored; the others follow chapter progress.
public enum SeriesStatus: String, Codable, CaseIterable, Sendable, Identifiable {
    case reading
    case planToRead
    case completed
    case onHold

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .reading: "Reading"
        case .planToRead: "Plan to read"
        case .completed: "Completed"
        case .onHold: "On hold"
        }
    }

    /// The only status worth storing. Anything else is derived from chapters.
    public static let storedOnHold = SeriesStatus.onHold.rawValue
}

/// Include, exclude, or leave a yes/no filter alone. Tap cycles any → include → exclude.
public enum TriFilter: Int, Codable, Sendable, CaseIterable {
    case any = 0
    case include = 1
    case exclude = 2

    public var cycled: TriFilter { TriFilter(rawValue: (rawValue + 1) % 3) ?? .any }

    public func allows(_ on: Bool) -> Bool {
        switch self {
        case .any: true
        case .include: on
        case .exclude: !on
        }
    }
}

public struct LibraryFilters: Equatable, Sendable {
    public var unread: TriFilter
    public var downloaded: TriFilter
    public var started: TriFilter
    public var statuses: Set<SeriesStatus>
    public var sources: Set<LibrarySourceKind>

    public init(
        unread: TriFilter = .any,
        downloaded: TriFilter = .any,
        started: TriFilter = .any,
        statuses: Set<SeriesStatus> = [],
        sources: Set<LibrarySourceKind> = []
    ) {
        self.unread = unread
        self.downloaded = downloaded
        self.started = started
        self.statuses = statuses
        self.sources = sources
    }

    public static let empty = LibraryFilters()

    /// How many filters the summary row and the toolbar dot count. Category tabs are separate.
    public var activeCount: Int {
        statuses.count + sources.count
            + (unread == .any ? 0 : 1)
            + (downloaded == .any ? 0 : 1)
            + (started == .any ? 0 : 1)
    }

    /// Names in sheet order: the tri-state rows, then status, then sources.
    public var summaryParts: [String] {
        var parts: [String] = []
        switch unread {
        case .include: parts.append("Unread")
        case .exclude: parts.append("No unread")
        case .any: break
        }
        switch downloaded {
        case .include: parts.append("Downloaded")
        case .exclude: parts.append("Not downloaded")
        case .any: break
        }
        switch started {
        case .include: parts.append("Started")
        case .exclude: parts.append("Not started")
        case .any: break
        }
        for status in SeriesStatus.allCases where statuses.contains(status) {
            parts.append(status.label)
        }
        for source in LibrarySourceKind.allCases where sources.contains(source) {
            parts.append(source.label)
        }
        return parts
    }

    /// "2 filters · Unread, Komga", or nil when nothing is filtered.
    public var summaryLine: String? {
        let count = activeCount
        guard count > 0 else { return nil }
        let noun = count == 1 ? "filter" : "filters"
        return "\(count) \(noun) · \(summaryParts.joined(separator: ", "))"
    }
}

extension LibraryFilters: Codable {
    private enum CodingKeys: String, CodingKey {
        case unread, downloaded, started, statuses, sources
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        unread = try container.decodeIfPresent(TriFilter.self, forKey: .unread) ?? .any
        downloaded = try container.decodeIfPresent(TriFilter.self, forKey: .downloaded) ?? .any
        started = try container.decodeIfPresent(TriFilter.self, forKey: .started) ?? .any
        statuses = try container.decodeIfPresent(Set<SeriesStatus>.self, forKey: .statuses) ?? []
        sources = try container.decodeIfPresent(Set<LibrarySourceKind>.self, forKey: .sources) ?? []
    }
}

public enum SeriesSort: String, Codable, CaseIterable, Sendable, Identifiable {
    case lastRead
    case unread
    case title
    case dateAdded
    case total

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .lastRead: "Last read"
        case .unread: "Unread count"
        case .title: "Title"
        case .dateAdded: "Date added"
        case .total: "Total chapters"
        }
    }
}

public struct LibraryOrdering: Equatable, Sendable {
    public var sort: SeriesSort
    /// Flips the sort's natural direction. Title stays A–Z until this is set.
    public var reversed: Bool

    public init(sort: SeriesSort = .dateAdded, reversed: Bool = false) {
        self.sort = sort
        self.reversed = reversed
    }

    public static let standard = LibraryOrdering()
}

extension LibraryOrdering: Codable {
    private enum CodingKeys: String, CodingKey { case sort, reversed }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sort = try container.decodeIfPresent(SeriesSort.self, forKey: .sort) ?? .dateAdded
        reversed = try container.decodeIfPresent(Bool.self, forKey: .reversed) ?? false
    }
}

public struct LibraryDisplay: Equatable, Sendable {
    public var grid: Bool
    public var showUnreadBadge: Bool
    public var showDownloadBadge: Bool
    public var showSourceBadge: Bool
    public var showTabCounts: Bool

    public init(
        grid: Bool = true,
        showUnreadBadge: Bool = true,
        showDownloadBadge: Bool = true,
        showSourceBadge: Bool = false,
        showTabCounts: Bool = true
    ) {
        self.grid = grid
        self.showUnreadBadge = showUnreadBadge
        self.showDownloadBadge = showDownloadBadge
        self.showSourceBadge = showSourceBadge
        self.showTabCounts = showTabCounts
    }

    public static let standard = LibraryDisplay()
}

extension LibraryDisplay: Codable {
    private enum CodingKeys: String, CodingKey {
        case grid, showUnreadBadge, showDownloadBadge, showSourceBadge, showTabCounts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        grid = try container.decodeIfPresent(Bool.self, forKey: .grid) ?? true
        showUnreadBadge = try container.decodeIfPresent(Bool.self, forKey: .showUnreadBadge) ?? true
        showDownloadBadge = try container.decodeIfPresent(Bool.self, forKey: .showDownloadBadge) ?? true
        showSourceBadge = try container.decodeIfPresent(Bool.self, forKey: .showSourceBadge) ?? false
        showTabCounts = try container.decodeIfPresent(Bool.self, forKey: .showTabCounts) ?? true
    }
}

/// What the cover badge draws. `unread` is nil once nothing is left, so only the total shows.
public struct ChapterBadge: Equatable, Sendable {
    public var unread: Int?
    public var total: Int

    public init(unread: Int?, total: Int) {
        self.unread = unread
        self.total = total
    }
}

public enum LibrarySeriesOrigin: Equatable, Sendable {
    case comic(String)
    case local(String)
    case saved(String)

    public var id: String {
        switch self {
        case .comic(let id): "comic:\(id)"
        case .local(let name): "local:\(name)"
        case .saved(let id): "saved:\(id)"
        }
    }
}

/// One series in the library grid: a local file, a group of local chapters, or a saved server series.
public struct LibrarySeries: Equatable, Sendable, Identifiable {
    public var origin: LibrarySeriesOrigin
    public var title: String
    public var alternativeTitles: [String]
    public var addedAt: Date
    public var lastReadAt: Date?
    public var categoryID: String?
    public var source: LibrarySourceKind
    public var unread: Int
    public var total: Int
    /// Chapters stored on this device. Local series count every chapter.
    public var downloaded: Int
    /// Chapter number shown as "Ch. X of Y". 0 when the series has not been opened.
    public var read: Int
    public var finishedChapters: Int
    /// Chapters a refresh found since the series was last opened, still unread: the gold badge (`NewChapters`).
    public var newChapters: Int
    public var onHold: Bool
    public var chapterIDs: [String]
    public var coverChapterID: String?
    public var contentType: ContentType

    public var id: String { origin.id }

    public init(
        origin: LibrarySeriesOrigin,
        title: String,
        alternativeTitles: [String] = [],
        addedAt: Date = .distantPast,
        lastReadAt: Date? = nil,
        categoryID: String? = nil,
        source: LibrarySourceKind,
        unread: Int,
        total: Int,
        downloaded: Int = 0,
        read: Int = 0,
        finishedChapters: Int = 0,
        newChapters: Int = 0,
        onHold: Bool = false,
        chapterIDs: [String] = [],
        coverChapterID: String? = nil,
        contentType: ContentType = .manga
    ) {
        self.contentType = contentType
        self.origin = origin
        self.title = title
        self.alternativeTitles = alternativeTitles
        self.addedAt = addedAt
        self.lastReadAt = lastReadAt
        self.categoryID = categoryID
        self.source = source
        self.unread = unread
        self.total = total
        self.downloaded = downloaded
        self.read = read
        self.finishedChapters = finishedChapters
        self.newChapters = newChapters
        self.onHold = onHold
        self.chapterIDs = chapterIDs
        self.coverChapterID = coverChapterID
    }

    /// Opened, or with chapters marked read (an extension series can have those without ever being opened here).
    public var started: Bool { lastReadAt != nil || read > 0 || finishedChapters > 0 }

    public var status: SeriesStatus {
        if onHold { return .onHold }
        if !started { return .planToRead }
        if total > 0, unread == 0 { return .completed }
        return .reading
    }

    public var badge: ChapterBadge? {
        guard total > 0 else { return nil }
        return ChapterBadge(unread: unread > 0 ? unread : nil, total: total)
    }

    public var progressFraction: Double {
        guard total > 0 else { return 0 }
        return Double(min(max(finishedChapters, 0), total)) / Double(total)
    }

    public var listStatus: String {
        if total <= 0 { return started ? "In progress" : "Not started" }
        if !started { return "\(total) \(Self.chapterWord(total)) · not started" }
        if unread == 0 { return "Finished · \(total) \(Self.chapterWord(total))" }
        return "Ch. \(max(read, 1)) of \(total) · \(unread) unread"
    }

    public var sourceDetail: String {
        downloaded > 0 ? "\(source.label) · \(downloaded) downloaded" : source.label
    }

    private static func chapterWord(_ count: Int) -> String { count == 1 ? "chapter" : "chapters" }
}

/// A file already on the device. Several files that share a series name are one series, one chapter each.
public struct LibraryChapterInput: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var seriesName: String?
    public var addedAt: Date
    public var lastReadAt: Date?
    public var categoryID: String?
    public var finished: Bool
    public var onHold: Bool
    public var contentType: ContentType

    public init(
        id: String, title: String, seriesName: String?, addedAt: Date, lastReadAt: Date?,
        categoryID: String?, finished: Bool, onHold: Bool, contentType: ContentType = .manga
    ) {
        self.contentType = contentType
        self.id = id
        self.title = title
        self.seriesName = seriesName
        self.addedAt = addedAt
        self.lastReadAt = lastReadAt
        self.categoryID = categoryID
        self.finished = finished
        self.onHold = onHold
    }
}

/// A Komga, Kavita, OPDS or external series kept in the library, with or without downloaded chapters.
public struct LibrarySavedInput: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var alternativeTitles: [String]
    public var addedAt: Date
    public var lastReadAt: Date?
    public var categoryID: String?
    public var source: LibrarySourceKind
    public var lastChapter: Int
    public var chapterCount: Int
    public var onHold: Bool
    public var contentType: ContentType
    /// How many chapters are read, for a source that keeps each chapter's state on its own (an installed extension).
    /// Unread and finished count from it, while "Ch. X of Y" still shows `lastChapter`. Nil counts every chapter up to
    /// `lastChapter` as read.
    public var readChapters: Int?
    /// The chapter count from before a refresh added chapters; nil when caught up (`NewChapters`).
    public var newChaptersBaseline: Int?

    public init(
        id: String, title: String, alternativeTitles: [String] = [], addedAt: Date, lastReadAt: Date?,
        categoryID: String?, source: LibrarySourceKind, lastChapter: Int, chapterCount: Int, onHold: Bool,
        contentType: ContentType = .manga, readChapters: Int? = nil, newChaptersBaseline: Int? = nil
    ) {
        self.contentType = contentType
        self.readChapters = readChapters
        self.newChaptersBaseline = newChaptersBaseline
        self.id = id
        self.title = title
        self.alternativeTitles = alternativeTitles
        self.addedAt = addedAt
        self.lastReadAt = lastReadAt
        self.categoryID = categoryID
        self.source = source
        self.lastChapter = lastChapter
        self.chapterCount = chapterCount
        self.onHold = onHold
    }
}

public struct LibraryTab: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var filter: CategoryFilter
    public var count: Int

    public init(id: String, title: String, filter: CategoryFilter, count: Int) {
        self.id = id
        self.title = title
        self.filter = filter
        self.count = count
    }
}

/// Preferences that used to live in separate keys, read once when the combined state is missing.
public struct LibraryLegacyPreferences: Equatable, Sendable {
    public var sortRaw: String
    public var unreadOnly: Bool
    public var sourceRaw: String
    public var isGrid: Bool

    public init(sortRaw: String, unreadOnly: Bool, sourceRaw: String, isGrid: Bool) {
        self.sortRaw = sortRaw
        self.unreadOnly = unreadOnly
        self.sourceRaw = sourceRaw
        self.isGrid = isGrid
    }
}

public struct LibraryScreenState: Equatable, Sendable {
    public static let storageKey = "libraryScreenState"

    public var filters: LibraryFilters
    public var ordering: LibraryOrdering
    public var display: LibraryDisplay
    /// Manga or Novels: the Library shows one at a time. Only applied while the novels switch is on.
    public var section: ContentType

    public init(
        filters: LibraryFilters = .empty,
        ordering: LibraryOrdering = .standard,
        display: LibraryDisplay = .standard,
        section: ContentType = .manga
    ) {
        self.filters = filters
        self.ordering = ordering
        self.display = display
        self.section = section
    }

    public static let standard = LibraryScreenState()

    /// Keeps sort, unread and grid. A file-type source (cbz, zip, images) is dropped: it is not a series source,
    /// and keeping it would hide every saved series the way the old screen did.
    public static func migrated(from legacy: LibraryLegacyPreferences) -> LibraryScreenState {
        var filters = LibraryFilters.empty
        if legacy.unreadOnly { filters.unread = .include }
        if let source = LibrarySourceKind(legacyToken: legacy.sourceRaw) {
            filters.sources = [source]
        }
        let sort: SeriesSort
        switch legacy.sortRaw {
        case "title": sort = .title
        case "lastRead": sort = .lastRead
        case "dateAdded": sort = .dateAdded
        case SeriesSort.unread.rawValue: sort = .unread
        case SeriesSort.total.rawValue: sort = .total
        default: sort = .dateAdded
        }
        var display = LibraryDisplay.standard
        display.grid = legacy.isGrid
        return LibraryScreenState(filters: filters, ordering: LibraryOrdering(sort: sort, reversed: false), display: display)
    }

    public func json() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    public static func decode(_ raw: String) -> LibraryScreenState? {
        guard let data = raw.data(using: .utf8), !raw.isEmpty else { return nil }
        return try? JSONDecoder().decode(LibraryScreenState.self, from: data)
    }
}

extension LibraryScreenState: Codable {
    private enum CodingKeys: String, CodingKey { case filters, ordering, display, section }

    /// The Type filter the switch replaced. Only read from a state saved before `section` existed.
    private struct LegacyTypeFilter: Decodable {
        var types: Set<ContentType>?
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        filters = try container.decodeIfPresent(LibraryFilters.self, forKey: .filters) ?? .empty
        ordering = try container.decodeIfPresent(LibraryOrdering.self, forKey: .ordering) ?? .standard
        display = try container.decodeIfPresent(LibraryDisplay.self, forKey: .display) ?? .standard
        if let section = try? container.decodeIfPresent(ContentType.self, forKey: .section) {
            self.section = section
        } else {
            // Novels alone in the old Type filter was the way to see only novels, so it opens on Novels.
            let legacy = try? container.decodeIfPresent(LegacyTypeFilter.self, forKey: .filters)
            section = legacy?.types == [.novel] ? .novel : .manga
        }
    }
}

public enum LibraryCatalog {
    /// One series per saved entry, plus local files those entries do not already account for.
    /// Downloaded chapters fold into a saved series only when exactly one saved series has that title.
    /// Two sources with the same name would otherwise swallow each other's files.
    public static func series(chapters: [LibraryChapterInput], saved: [LibrarySavedInput]) -> [LibrarySeries] {
        var claimed = Set<String>()
        var titleCount: [String: Int] = [:]
        for item in saved {
            titleCount[item.title.trimmingCharacters(in: .whitespacesAndNewlines), default: 0] += 1
        }
        // Each chapter's series name is trimmed once and the chapters grouped by it, so matching a saved series is a
        // lookup rather than a pass over every chapter (saved series × chapters on a big library).
        var byName: [String: [LibraryChapterInput]] = [:]
        var nameOrder: [String] = []
        var singles: [LibraryChapterInput] = []
        for chapter in chapters {
            if let name = normalized(chapter.seriesName) {
                if byName[name] == nil { nameOrder.append(name) }
                byName[name, default: []].append(chapter)
            } else {
                singles.append(chapter)
            }
        }
        var built: [LibrarySeries] = []
        for item in saved {
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let matched: [LibraryChapterInput]
            if titleCount[title] == 1, let named = byName[title] {
                matched = named.filter { !claimed.contains($0.id) }
            } else {
                matched = []
            }
            matched.forEach { claimed.insert($0.id) }
            built.append(makeSaved(item, downloads: matched))
        }
        for name in nameOrder {
            let rest = (byName[name] ?? []).filter { !claimed.contains($0.id) }
            if !rest.isEmpty { built.append(makeLocal(name: name, chapters: rest)) }
        }
        for chapter in singles where !claimed.contains(chapter.id) {
            built.append(makeComic(chapter))
        }
        return built
    }

    /// `type` is the Library's Manga or Novels side; nil keeps both, as the Library does while novels are off.
    public static func filtered(
        _ items: [LibrarySeries], type: ContentType? = nil, category: CategoryFilter, filters: LibraryFilters, query: String
    ) -> [LibrarySeries] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Folded once here, not once per series.
        let search = TitleSearch.Query(term)
        return items.filter { series in
            if let type, series.contentType != type { return false }
            guard category.includes(categoryID: series.categoryID) else { return false }
            guard filters.unread.allows(series.unread > 0) else { return false }
            guard filters.downloaded.allows(series.downloaded > 0) else { return false }
            guard filters.started.allows(series.started) else { return false }
            if !filters.statuses.isEmpty, !filters.statuses.contains(series.status) { return false }
            if !filters.sources.isEmpty, !filters.sources.contains(series.source) { return false }
            if term.isEmpty { return true }
            return TitleSearch.matches(search, title: series.title, alternativeTitles: series.alternativeTitles)
        }
    }

    public static func sorted(_ items: [LibrarySeries], by ordering: LibraryOrdering) -> [LibrarySeries] {
        if ordering.sort == .title {
            // Each title is lowercased and split once, not on each of the n log n comparisons.
            let keyed = items.map { (series: $0, key: NaturalSortKey($0.title)) }
            return keyed.sorted { lhs, rhs in
                let rank = NaturalSortKey.compare(lhs.key, rhs.key)
                let directed = ordering.reversed ? -rank : rank
                if directed == 0 { return lhs.series.id < rhs.series.id }
                return directed < 0
            }.map(\.series)
        }
        return items.sorted { lhs, rhs in
            let rank = compare(lhs, rhs, sort: ordering.sort)
            let directed = ordering.reversed ? -rank : rank
            if directed == 0 { return lhs.id < rhs.id }
            return directed < 0
        }
    }

    public static func arrange(
        chapters: [LibraryChapterInput],
        saved: [LibrarySavedInput],
        type: ContentType? = nil,
        category: CategoryFilter,
        filters: LibraryFilters,
        ordering: LibraryOrdering,
        query: String
    ) -> [LibrarySeries] {
        sorted(
            filtered(series(chapters: chapters, saved: saved), type: type, category: category, filters: filters, query: query),
            by: ordering
        )
    }

    /// Counts follow every filter except category, so each tab shows how many series it would list on this side.
    /// One pass: the series are filtered once, then counted by category. `includesDefault` false leaves out the
    /// Default (uncategorized) tab for a screen that doesn't show it.
    public static func tabs(
        series: [LibrarySeries],
        type: ContentType? = nil,
        categories: [(id: String, name: String)],
        filters: LibraryFilters,
        query: String,
        includesDefault: Bool = true
    ) -> [LibraryTab] {
        let matching = filtered(series, type: type, category: .all, filters: filters, query: query)
        var uncategorized = 0
        var byCategory: [String: Int] = [:]
        for item in matching {
            if let id = item.categoryID { byCategory[id, default: 0] += 1 } else { uncategorized += 1 }
        }
        var tabs = [LibraryTab(id: CategoryFilter.all.storageKey, title: "All", filter: .all, count: matching.count)]
        if includesDefault {
            tabs.append(LibraryTab(id: CategoryFilter.uncategorized.storageKey, title: "Default", filter: .uncategorized, count: uncategorized))
        }
        for category in categories {
            let filter = CategoryFilter.category(category.id)
            tabs.append(LibraryTab(id: filter.storageKey, title: category.name, filter: filter, count: byCategory[category.id] ?? 0))
        }
        return tabs
    }

    private static func normalized(_ name: String?) -> String? {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func makeSaved(_ item: LibrarySavedInput, downloads: [LibraryChapterInput]) -> LibrarySeries {
        let ordered = orderedChapters(downloads)
        let total = max(item.chapterCount, 0)
        let reached = max(item.lastChapter, 0)
        // Chapters actually read, for a source that keeps each one's state; else every chapter up to the one read last.
        let readCount = item.readChapters.map { max($0, 0) }
        let lastReadAt = ([item.lastReadAt] + ordered.compactMap(\.lastReadAt)).compactMap { $0 }.max()
        let started = lastReadAt != nil || reached > 0 || (readCount ?? 0) > 0
        // `read` is the position for "Ch. X of Y"; `finished` is how many chapters are done, which unread counts from.
        let read: Int
        let finished: Int
        let unread: Int
        if total == 0 {
            read = reached
            finished = 0
            unread = 0
        } else if !started {
            read = 0
            finished = 0
            unread = total
        } else {
            read = min(reached, total)
            finished = min(readCount ?? read, total)
            unread = total - finished
        }
        return LibrarySeries(
            origin: .saved(item.id),
            title: item.title,
            alternativeTitles: item.alternativeTitles,
            addedAt: item.addedAt,
            lastReadAt: lastReadAt,
            categoryID: item.categoryID ?? sharedCategory(ordered),
            source: item.source,
            unread: unread,
            total: total,
            downloaded: ordered.count,
            read: read,
            finishedChapters: finished,
            newChapters: NewChapters.count(chapterCount: total, baseline: item.newChaptersBaseline, unread: unread),
            onHold: item.onHold || ordered.contains(where: \.onHold),
            chapterIDs: ordered.map(\.id),
            coverChapterID: coverID(ordered),
            contentType: item.contentType
        )
    }

    private static func makeLocal(name: String, chapters: [LibraryChapterInput]) -> LibrarySeries {
        let ordered = orderedChapters(chapters)
        let counts = localCounts(ordered)
        return LibrarySeries(
            origin: .local(name),
            title: name,
            addedAt: ordered.map(\.addedAt).min() ?? .distantPast,
            lastReadAt: ordered.compactMap(\.lastReadAt).max(),
            categoryID: sharedCategory(ordered),
            source: .device,
            unread: counts.unread,
            total: counts.total,
            downloaded: counts.total,
            read: counts.read,
            finishedChapters: counts.finished,
            onHold: ordered.contains(where: \.onHold),
            chapterIDs: ordered.map(\.id),
            coverChapterID: coverID(ordered),
            contentType: contentType(of: ordered)
        )
    }

    private static func makeComic(_ chapter: LibraryChapterInput) -> LibrarySeries {
        let counts = localCounts([chapter])
        return LibrarySeries(
            origin: .comic(chapter.id),
            title: chapter.title,
            addedAt: chapter.addedAt,
            lastReadAt: chapter.lastReadAt,
            categoryID: chapter.categoryID,
            source: .device,
            unread: counts.unread,
            total: counts.total,
            downloaded: 1,
            read: counts.read,
            finishedChapters: counts.finished,
            onHold: chapter.onHold,
            chapterIDs: [chapter.id],
            coverChapterID: chapter.id,
            contentType: chapter.contentType
        )
    }

    /// A series of novels is a novel; one that mixes files (or has none) counts as manga.
    private static func contentType(of chapters: [LibraryChapterInput]) -> ContentType {
        !chapters.isEmpty && chapters.allSatisfy { $0.contentType == .novel } ? .novel : .manga
    }

    private static func orderedChapters(_ chapters: [LibraryChapterInput]) -> [LibraryChapterInput] {
        naturalSort(chapters, by: \.title)
    }

    /// Unread is chapters not finished, so a file you are in the middle of still shows on the badge.
    private static func localCounts(_ ordered: [LibraryChapterInput]) -> (unread: Int, total: Int, read: Int, finished: Int) {
        let total = ordered.count
        let finished = ordered.filter(\.finished).count
        let unread = total - finished
        let started = ordered.contains { $0.lastReadAt != nil }
        let read: Int
        if !started {
            read = 0
        } else if finished == 0 {
            read = min(1, total)
        } else {
            read = finished
        }
        return (unread, total, read, finished)
    }

    /// The cover of the chapter opened most recently, or the first chapter when none has been opened.
    private static func coverID(_ ordered: [LibraryChapterInput]) -> String? {
        guard let first = ordered.first else { return nil }
        guard let latest = ordered.compactMap(\.lastReadAt).max() else { return first.id }
        return ordered.last { $0.lastReadAt == latest }?.id ?? first.id
    }

    private static func sharedCategory(_ chapters: [LibraryChapterInput]) -> String? {
        let ids = Set(chapters.compactMap(\.categoryID))
        return ids.count == 1 ? ids.first : nil
    }

    /// Negative when `lhs` should come first in the sort's natural direction.
    private static func compare(_ lhs: LibrarySeries, _ rhs: LibrarySeries, sort: SeriesSort) -> Int {
        switch sort {
        case .lastRead:
            switch (lhs.lastReadAt, rhs.lastReadAt) {
            case let (left?, right?) where left != right:
                return left > right ? -1 : 1
            case (.some, .none):
                return -1
            case (.none, .some):
                return 1
            default:
                if lhs.addedAt != rhs.addedAt { return lhs.addedAt > rhs.addedAt ? -1 : 1 }
                return 0
            }
        case .unread:
            if lhs.unread != rhs.unread { return lhs.unread > rhs.unread ? -1 : 1 }
            return 0
        case .title:
            return naturalCompare(lhs.title, rhs.title)
        case .dateAdded:
            if lhs.addedAt != rhs.addedAt { return lhs.addedAt > rhs.addedAt ? -1 : 1 }
            return 0
        case .total:
            if lhs.total != rhs.total { return lhs.total > rhs.total ? -1 : 1 }
            return 0
        }
    }
}
