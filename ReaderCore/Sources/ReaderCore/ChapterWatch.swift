import Foundation

/// A chapter (book or acquisition entry) found on a server. `series` is a key unique per server and series.
public struct WatchedChapter: Codable, Hashable, Sendable {
    public var id: String
    public var series: String
    public var seriesTitle: String
    public var title: String
    /// What the Updates list needs to show and open the chapter: the server, its cover, and the sub-catalog to open.
    public var serverID: UUID?
    public var thumbnail: URL?
    public var link: URL?

    public init(
        id: String, series: String, seriesTitle: String, title: String,
        serverID: UUID? = nil, thumbnail: URL? = nil, link: URL? = nil
    ) {
        self.id = id
        self.series = series
        self.seriesTitle = seriesTitle
        self.title = title
        self.serverID = serverID
        self.thumbnail = thumbnail
        self.link = link
    }
}

/// Remembers which chapter ids were seen per series and reports the ones that appear later.
public struct ChapterWatch: Codable, Equatable, Sendable {
    public static let maxAlertsPerRun = 5

    // shortcut: seen ids only grow, fine for a few hundred chapters per series; prune if a server holds far more.
    public private(set) var seen: [String: Set<String>] = [:]

    public init() {}

    /// Diffs a fresh fetch against what was seen. A series with no baseline is recorded silently, so the first run
    /// and newly added series never alert. At most `limit` chapters come back; all new ones are marked seen.
    public mutating func update(with fetched: [WatchedChapter], limit: Int = maxAlertsPerRun) -> [WatchedChapter] {
        var new: [WatchedChapter] = []
        for (series, chapters) in Dictionary(grouping: fetched, by: \.series) {
            let ids = Set(chapters.map(\.id))
            if let known = seen[series] {
                new += chapters.filter { !known.contains($0.id) }
                seen[series] = known.union(ids)
            } else {
                seen[series] = ids
            }
        }
        return Array(new.sorted { ($0.series, $0.id) < ($1.series, $1.id) }.prefix(limit))
    }
}
