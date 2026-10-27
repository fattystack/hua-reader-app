#if DEBUG
import Foundation
import ReaderCore

/// `-UITestTracking`: signed-in AniList and MyAnimeList backed by canned results, so UI tests need no network or account.
struct StubTracker: Tracker {
    static let results = [
        TrackerEntry(id: 101, title: "Ashen Tide", totalChapters: 64),
        TrackerEntry(id: 102, title: "Ashen Tide: Lighthouse Days"),
        TrackerEntry(id: 103, title: "Tide of Ash", totalChapters: 12),
    ]

    func search(_ title: String) async throws -> [TrackerEntry] { Self.results }
    func entry(id: Int) async throws -> TrackerEntry? { Self.results.first { $0.id == id } }
    func update(id: Int, chaptersRead: Int, status: TrackerStatus, score: Double?) async throws -> TrackerEntry {
        var entry = Self.results.first { $0.id == id } ?? Self.results[0]
        entry.progress = chaptersRead
        entry.status = status
        return entry
    }
}
#endif
