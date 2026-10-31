import Foundation

public enum TrackerStatus: String, Codable, Sendable, CaseIterable {
    case reading, completed, onHold, dropped, planning, rereading
}

/// What a tracking service files a series as. Everything that is not a light novel counts as manga.
public enum TrackerFormat: String, Codable, Sendable {
    case manga, novel
}

/// A series on a tracking service. Search results carry no status; `progress` is chapters read.
public struct TrackerEntry: Hashable, Sendable {
    public var id: Int
    public var title: String
    public var coverURL: URL?
    public var totalChapters: Int?
    public var status: TrackerStatus?
    public var progress: Int
    public var score: Double
    /// nil when the service did not say, which is the case for every service before this field was requested.
    public var format: TrackerFormat?

    public init(id: Int, title: String, coverURL: URL? = nil, totalChapters: Int? = nil,
                status: TrackerStatus? = nil, progress: Int = 0, score: Double = 0, format: TrackerFormat? = nil) {
        self.id = id
        self.title = title
        self.coverURL = coverURL
        self.totalChapters = totalChapters
        self.status = status
        self.progress = progress
        self.score = score
        self.format = format
    }
}

public enum TrackerError: Error, Equatable, Sendable {
    case unauthorized
    case rateLimited(retryAfter: TimeInterval?)
    case graphQL([String])
    case http(Int)
    case decoding
}

/// The surface shared by the tracking services (AniList, MyAnimeList).
public protocol Tracker: Sendable {
    func search(_ title: String) async throws -> [TrackerEntry]
    /// `search(_:)` narrowed to light novels when `novels` is true. Services that cannot filter put novels first instead.
    func search(_ title: String, novels: Bool) async throws -> [TrackerEntry]
    /// The logged-in user's entry for a series, with its metadata; nil when the series is not on their list.
    func entry(id: Int) async throws -> TrackerEntry?
    func update(id: Int, chaptersRead: Int, status: TrackerStatus, score: Double?) async throws -> TrackerEntry
}

public extension Tracker {
    /// Trackers that do not tell novels apart fall back to the plain search.
    func search(_ title: String, novels: Bool) async throws -> [TrackerEntry] { try await search(title) }
}

public enum TrackerSync {
    public struct Change: Equatable, Sendable {
        public var progress: Int
        public var status: TrackerStatus
    }

    /// What to push when `chapter` is finished, or nil when nothing should change. Progress never goes down.
    public static func change(remote: TrackerEntry?, chapter: Int) -> Change? {
        guard chapter > (remote?.progress ?? 0) else { return nil }
        if let total = remote?.totalChapters, chapter >= total { return Change(progress: chapter, status: .completed) }
        let status = remote?.status
        return Change(progress: chapter, status: status == nil || status == .planning ? .reading : status!)
    }
}
