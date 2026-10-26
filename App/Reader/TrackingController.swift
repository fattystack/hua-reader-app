import Foundation
import Observation
import ReaderCore

/// AniList sign-in state and progress sync. No UI yet; views will call these later.
@MainActor
@Observable
final class TrackingController {
    // shortcut: placeholder until Eric registers an AniList API client at anilist.co/settings/developer.
    static let clientID = "ANILIST_CLIENT_ID"

    private static let tokenKey = UUID(uuidString: "A71157A7-0000-4000-8000-000000000001")!
    private static let expiryKey = "anilist.tokenExpiry"
    private static let linksKey = "anilist.links"

    private(set) var token: String?
    private let defaults: UserDefaults

    var isSignedIn: Bool { token != nil }
    var authorizeURL: URL? { AniListAuth.authorizeURL(clientID: Self.clientID) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let expiry = defaults.object(forKey: Self.expiryKey) as? Date
        if expiry.map({ $0 > .now }) ?? true { token = Keychain.password(for: Self.tokenKey) }
    }

    /// Handles the OAuth redirect; false when it carries no token.
    @discardableResult
    func signIn(callbackURL: URL) -> Bool {
        guard let parsed = AniListAuth.parseToken(from: callbackURL) else { return false }
        Keychain.setPassword(parsed.token, for: Self.tokenKey)
        defaults.set(Date.now.addingTimeInterval(parsed.expiresIn), forKey: Self.expiryKey)
        token = parsed.token
        return true
    }

    func signOut() {
        Keychain.setPassword("", for: Self.tokenKey)
        defaults.removeObject(forKey: Self.expiryKey)
        token = nil
    }

    // shortcut: series name -> AniList media id in UserDefaults, not on the SwiftData models; move it there when the link UI lands.
    private var links: [String: Int] {
        get { (try? JSONDecoder().decode([String: Int].self, from: defaults.data(forKey: Self.linksKey) ?? Data())) ?? [:] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.linksKey) }
    }

    func link(series: String) -> Int? { links[series] }
    func setLink(series: String, mediaID: Int?) { links[series] = mediaID }

    /// Pushes a finished chapter to AniList when the series is linked and the chapter is ahead of the remote progress.
    func recordFinished(chapter: Int, series: String, using tracker: (any Tracker)? = nil) async {
        guard let id = links[series], let tracker = tracker ?? token.map({ AniList(token: $0) }) else { return }
        do {
            let remote = try await tracker.entry(id: id)
            guard let change = TrackerSync.change(remote: remote, chapter: chapter) else { return }
            _ = try await tracker.update(id: id, chaptersRead: change.progress, status: change.status, score: nil)
        } catch TrackerError.unauthorized {
            signOut()
        } catch {
            // shortcut: failed syncs (offline, rate limit) are dropped, not queued; add a retry queue if it matters.
        }
    }
}
