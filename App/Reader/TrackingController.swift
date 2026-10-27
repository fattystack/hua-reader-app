import Foundation
import Observation
import ReaderCore

/// A series' AniList match, kept with its title and cover so the sheet can show it without a network call.
struct TrackerLink: Codable, Hashable {
    var id: Int
    var title: String
    var coverURL: URL?
    var totalChapters: Int?

    var entry: TrackerEntry { TrackerEntry(id: id, title: title, coverURL: coverURL, totalChapters: totalChapters) }
}

/// AniList sign-in state, series links and progress sync.
@MainActor
@Observable
final class TrackingController {
    // shortcut: placeholder until Eric registers an AniList API client at anilist.co/settings/developer.
    static let clientID = "ANILIST_CLIENT_ID"
    /// The redirect URL registered with the AniList client must be `reader-anilist://auth`.
    static let callbackScheme = "reader-anilist"

    private static let tokenKey = UUID(uuidString: "A71157A7-0000-4000-8000-000000000001")!
    private static let expiryKey = "anilist.tokenExpiry"
    private static let linksKey = "anilist.links"
    private static let pendingKey = "anilist.pending"

    private(set) var token: String?
    private let defaults: UserDefaults
    private var stub: (any Tracker)?

    var isSignedIn: Bool { token != nil }
    var isConfigured: Bool { Self.clientID != "ANILIST_CLIENT_ID" }
    var authorizeURL: URL? { AniListAuth.authorizeURL(clientID: Self.clientID) }
    /// The AniList client for the signed-in user.
    var client: (any Tracker)? { stub ?? token.map { AniList(token: $0) } }

    // shortcut: series name -> match in UserDefaults, not on the SwiftData models; move it there if links must survive renames or backups.
    private var links: [String: TrackerLink] {
        didSet { defaults.set(try? JSONEncoder().encode(links), forKey: Self.linksKey) }
    }

    /// Finished chapters that failed to sync, highest per series, retried on sign-in, foreground and the next push.
    private(set) var pending: [String: Int] {
        didSet { defaults.set(try? JSONEncoder().encode(pending), forKey: Self.pendingKey) }
    }

    init(defaults: UserDefaults = .standard) {
        var defaults = defaults
        #if DEBUG
        // UI tests start unlinked in their own store, so the real links are never wiped.
        if ProcessInfo.processInfo.arguments.contains("-UITestTracking") {
            defaults = UserDefaults(suiteName: "ui-test-tracking")!
            defaults.removePersistentDomain(forName: "ui-test-tracking")
        }
        #endif
        self.defaults = defaults
        links = (try? JSONDecoder().decode([String: TrackerLink].self, from: defaults.data(forKey: Self.linksKey) ?? Data())) ?? [:]
        pending = (try? JSONDecoder().decode([String: Int].self, from: defaults.data(forKey: Self.pendingKey) ?? Data())) ?? [:]
        let expiry = defaults.object(forKey: Self.expiryKey) as? Date
        if expiry.map({ $0 > .now }) ?? true { token = Keychain.password(for: Self.tokenKey) }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITestTracking") {
            token = "ui-test"
            stub = StubTracker()
        }
        #endif
    }

    /// Handles the OAuth redirect; false when it carries no token.
    @discardableResult
    func signIn(callbackURL: URL) -> Bool {
        guard let parsed = AniListAuth.parseToken(from: callbackURL) else { return false }
        Keychain.setPassword(parsed.token, for: Self.tokenKey)
        defaults.set(Date.now.addingTimeInterval(parsed.expiresIn), forKey: Self.expiryKey)
        token = parsed.token
        Task { await retryPending() }
        return true
    }

    func signOut() {
        Keychain.setPassword("", for: Self.tokenKey)
        defaults.removeObject(forKey: Self.expiryKey)
        token = nil
        stub = nil
    }

    func link(series: String) -> TrackerLink? { links[series] }

    func setLink(series: String, entry: TrackerEntry?) {
        links[series] = entry.map { TrackerLink(id: $0.id, title: $0.title, coverURL: $0.coverURL, totalChapters: $0.totalChapters) }
    }

    /// Queues a finished chapter for AniList when the series is linked, then pushes the queue.
    /// Nothing is sent while incognito or when the title carries no chapter number.
    func recordFinished(title: String, series: String, using tracker: (any Tracker)? = nil) async {
        guard Privacy.recordsProgress, let link = links[series], tracker ?? client != nil,
              let key = SeriesMigration.chapterKey(title), key.unit == .chapter,
              let chapter = Int(exactly: key.number.rounded(.down)), chapter < 100_000,
              // A bare number such as "Mob Psycho 100" past the known chapter count is a title, not progress.
              link.totalChapters.map({ chapter <= $0 }) ?? true else { return }
        pending[series] = max(pending[series] ?? 0, chapter)
        await retryPending(using: tracker)
    }

    /// Pushes every queued chapter that is ahead of the remote progress. A failed push keeps the rest queued;
    /// an expired token signs out and keeps the queue for the next sign-in.
    func retryPending(using tracker: (any Tracker)? = nil) async {
        guard Privacy.recordsProgress, let tracker = tracker ?? client else { return }
        for (series, chapter) in pending {
            guard let id = links[series]?.id else { pending[series] = nil; continue }
            do {
                if let change = TrackerSync.change(remote: try await tracker.entry(id: id), chapter: chapter) {
                    _ = try await tracker.update(id: id, chaptersRead: change.progress, status: change.status, score: nil)
                }
                if pending[series].map({ $0 <= chapter }) ?? false { pending[series] = nil }
            } catch TrackerError.unauthorized {
                signOut()
                return
            } catch {
                return
            }
        }
    }
}
