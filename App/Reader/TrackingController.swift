import AuthenticationServices
import Foundation
import Observation
import ReaderCore
import SwiftUI

/// A series' match on a tracking service, kept with its title and cover so the sheet can show it without a network call.
struct TrackerLink: Codable, Hashable {
    var id: Int
    var title: String
    var coverURL: URL?
    var totalChapters: Int?

    var entry: TrackerEntry { TrackerEntry(id: id, title: title, coverURL: coverURL, totalChapters: totalChapters) }
}

enum TrackingService: String, CaseIterable, Identifiable {
    case aniList, mal

    var id: String { rawValue }
    var name: String { self == .aniList ? "AniList" : "MyAnimeList" }

    static let aniListClientID = "55135"
    static let malClientID = "ad9bb1b78c748791f4c6922208ba978f"
    /// The redirect URL registered with the AniList client must be `reader-anilist://auth`.
    static let aniListScheme = "reader-anilist"
    /// The redirect URL registered with the MAL client must be `reader://mal`.
    static let malScheme = "reader"

    // The AniList keys predate MAL and must stay as they are.
    fileprivate var prefix: String { self == .aniList ? "anilist" : "mal" }
    fileprivate var tokenKey: UUID {
        UUID(uuidString: self == .aniList ? "A71157A7-0000-4000-8000-000000000001" : "A71157A7-0000-4000-8000-000000000002")!
    }
    fileprivate static let malRefreshKey = UUID(uuidString: "A71157A7-0000-4000-8000-000000000003")!
}

/// Sign-in state, series links and progress sync for one tracking service.
@MainActor
@Observable
final class TrackingController {
    let service: TrackingService
    private let expiryKey: String
    private let linksKey: String
    private let pendingKey: String

    private(set) var token: String?
    private let defaults: UserDefaults
    private var stub: (any Tracker)?
    /// The MAL refresh under way. Every caller that meets an expired token waits on this one: MAL rotates the refresh
    /// token, so a second refresh with the old one would be refused and sign out the user the first had just renewed.
    private var refreshing: Task<RefreshResult, Never>?

    enum RefreshResult: Equatable {
        case refreshed
        /// MAL refused the refresh token, or there is none: signing in again is the only way back.
        case rejected
        /// MAL couldn't be reached. The tokens and the queue are kept for the next try.
        case unreachable
    }

    var isSignedIn: Bool { token != nil }

    /// MAL holds a refresh token, so a missing access token (it ran out while MAL couldn't be reached) can be renewed.
    private var canRefresh: Bool {
        service == .mal && stub == nil && !(Keychain.password(for: TrackingService.malRefreshKey) ?? "").isEmpty
    }
    /// The client for the signed-in user.
    var client: (any Tracker)? {
        stub ?? token.map { service == .aniList ? AniList(token: $0) as any Tracker : MyAnimeList(token: $0) }
    }

    // shortcut: series name -> match in UserDefaults, not on the SwiftData models; move it there if links must survive renames or backups.
    private var links: [String: TrackerLink] {
        didSet { defaults.set(try? JSONEncoder().encode(links), forKey: linksKey) }
    }

    /// Finished chapters that failed to sync, highest per series, retried on sign-in, foreground and the next push.
    private(set) var pending: [String: Int] {
        didSet { defaults.set(try? JSONEncoder().encode(pending), forKey: pendingKey) }
    }

    init(_ service: TrackingService = .aniList, defaults: UserDefaults = .standard) {
        self.service = service
        expiryKey = "\(service.prefix).tokenExpiry"
        linksKey = "\(service.prefix).links"
        pendingKey = "\(service.prefix).pending"
        var defaults = defaults
        #if DEBUG
        // UI tests start unlinked in their own store, so the real links are never wiped.
        if ProcessInfo.processInfo.arguments.contains("-UITestTracking") {
            defaults = UserDefaults(suiteName: "ui-test-tracking")!
            defaults.removePersistentDomain(forName: "ui-test-tracking")
        }
        #endif
        self.defaults = defaults
        links = (try? JSONDecoder().decode([String: TrackerLink].self, from: defaults.data(forKey: linksKey) ?? Data())) ?? [:]
        pending = (try? JSONDecoder().decode([String: Int].self, from: defaults.data(forKey: pendingKey) ?? Data())) ?? [:]
        let expiry = defaults.object(forKey: expiryKey) as? Date
        if expiry.map({ $0 > .now }) ?? true {
            token = Keychain.password(for: service.tokenKey)
        } else if service == .mal {
            Task { if await refresh() == .refreshed { await retryPending() } }
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITestTracking") {
            token = "ui-test"
            stub = StubTracker()
        }
        #endif
    }

    /// Runs the service's OAuth flow in a web authentication session; throws on failure, cancel included.
    func signIn(using webAuth: WebAuthenticationSession) async throws {
        switch service {
        case .aniList:
            guard let url = AniListAuth.authorizeURL(clientID: TrackingService.aniListClientID) else { return }
            let callback = try await webAuth.authenticate(using: url, callbackURLScheme: TrackingService.aniListScheme)
            guard let parsed = AniListAuth.parseToken(from: callback) else { throw TrackingError.noToken(service) }
            store(token: parsed.token, expiresIn: parsed.expiresIn)
        case .mal:
            let verifier = MALAuth.makeVerifier()
            let state = MALAuth.makeVerifier(length: 32)
            guard let url = MALAuth.authorizeURL(clientID: TrackingService.malClientID, codeVerifier: verifier, state: state) else { return }
            let callback = try await webAuth.authenticate(using: url, callbackURLScheme: TrackingService.malScheme)
            guard let code = MALAuth.parseCode(from: callback, expectedState: state) else { throw TrackingError.noToken(service) }
            let request = MALAuth.tokenRequest(clientID: TrackingService.malClientID, code: code, codeVerifier: verifier)
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let parsed = MALAuth.parseToken(data) else { throw TrackingError.noToken(service) }
            store(mal: parsed)
        }
        Task { await retryPending() }
    }

    private func store(token: String, expiresIn: TimeInterval) {
        Keychain.setPassword(token, for: service.tokenKey)
        defaults.set(Date.now.addingTimeInterval(expiresIn), forKey: expiryKey)
        self.token = token
    }

    private func store(mal parsed: MALAuth.Token) {
        Keychain.setPassword(parsed.refreshToken, for: TrackingService.malRefreshKey)
        store(token: parsed.accessToken, expiresIn: parsed.expiresIn)
    }

    /// Swaps the stored MAL refresh token for a new access token, once at a time.
    private func refresh() async -> RefreshResult {
        if let refreshing { return await refreshing.value }
        let task = Task { await requestRefresh() }
        refreshing = task
        let result = await task.value
        refreshing = nil
        return result
    }

    private func requestRefresh() async -> RefreshResult {
        guard service == .mal, let refreshToken = Keychain.password(for: TrackingService.malRefreshKey), !refreshToken.isEmpty
        else { return .rejected }
        let request = MALAuth.refreshRequest(clientID: TrackingService.malClientID, refreshToken: refreshToken)
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { return .unreachable }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let parsed = MALAuth.parseToken(data) else { return Self.refreshFailure(status: status) }
        store(mal: parsed)
        return .refreshed
    }

    /// A refresh MAL answered without a token: a 4xx is MAL refusing it (`invalid_grant`, a revoked app); anything else
    /// (a 5xx, a captive portal's page) says nothing about the token, so it is tried again later.
    nonisolated static func refreshFailure(status: Int) -> RefreshResult {
        (400..<500).contains(status) && status != 429 ? .rejected : .unreachable
    }

    func signOut() {
        Keychain.setPassword("", for: service.tokenKey)
        if service == .mal { Keychain.setPassword("", for: TrackingService.malRefreshKey) }
        defaults.removeObject(forKey: expiryKey)
        token = nil
        stub = nil
    }

    func link(series: String) -> TrackerLink? { links[series] }

    func setLink(series: String, entry: TrackerEntry?) {
        links[series] = entry.map { TrackerLink(id: $0.id, title: $0.title, coverURL: $0.coverURL, totalChapters: $0.totalChapters) }
    }

    /// Gives `new` the link `old` has, when `new` has none. `old` keeps it: another series (a downloaded copy, say)
    /// can go by that title.
    @discardableResult
    func copyLink(from old: String, to new: String) -> Bool {
        guard old != new, !new.isEmpty, let link = links[old], links[new] == nil else { return false }
        links[new] = link
        return true
    }

    /// Links the series not linked yet, in one write. A series linked already keeps its link. Returns the series linked.
    @discardableResult
    func adopt(_ entries: [String: TrackerEntry]) -> Set<String> {
        var updated = links
        var adopted = Set<String>()
        for (series, entry) in entries where !series.isEmpty && updated[series] == nil {
            updated[series] = TrackerLink(id: entry.id, title: entry.title, coverURL: entry.coverURL, totalChapters: entry.totalChapters)
            adopted.insert(series)
        }
        if !adopted.isEmpty { links = updated }
        return adopted
    }

    /// Queues a finished chapter when the series is linked, then pushes the queue. A MAL token that ran out while MAL
    /// couldn't be reached still queues it, for the refresh to send.
    /// Nothing is sent while incognito or when the title carries no chapter number.
    func recordFinished(title: String, series: String, using tracker: (any Tracker)? = nil) async {
        guard Privacy.recordsProgress, let link = links[series], tracker ?? client != nil || canRefresh,
              let key = SeriesMigration.chapterKey(title), key.unit == .chapter,
              let chapter = Int(exactly: key.number.rounded(.down)), chapter < 100_000,
              // A bare number such as "Mob Psycho 100" past the known chapter count is a title, not progress.
              link.totalChapters.map({ chapter <= $0 }) ?? true else { return }
        pending[series] = max(pending[series] ?? 0, chapter)
        await retryPending(using: tracker)
    }

    /// Pushes every queued chapter that is ahead of the remote progress. A failed push keeps the rest queued;
    /// an expired token signs out and keeps the queue for the next sign-in. MAL first trades its refresh token for a new
    /// one, since its access token runs out after a month and the app can be open when it does.
    func retryPending(using given: (any Tracker)? = nil, refreshed: Bool = false) async {
        guard Privacy.recordsProgress else { return }
        // The access token ran out while MAL couldn't be reached (offline at launch, say): renew it before pushing, and
        // with nothing queued too, since until then MAL shows as signed out and no series can be linked.
        if given == nil, client == nil, canRefresh {
            switch await refresh() {
            case .refreshed: break
            case .unreachable: return
            case .rejected: signOut(); return
            }
        }
        guard let tracker = given ?? client else { return }
        let usedToken = token
        for (series, chapter) in pending {
            guard let id = links[series]?.id else { pending[series] = nil; continue }
            do {
                if let change = TrackerSync.change(remote: try await tracker.entry(id: id), chapter: chapter) {
                    _ = try await tracker.update(id: id, chaptersRead: change.progress, status: change.status, score: nil)
                }
                if pending[series].map({ $0 <= chapter }) ?? false { pending[series] = nil }
            } catch TrackerError.unauthorized {
                // A tracker handed in (tests, the UI-test stub) has no token to refresh.
                guard given == nil, stub == nil, !refreshed else { signOut(); return }
                // Another push renewed the token while this one was out: try again with the new one.
                if token != usedToken {
                    await retryPending(refreshed: true)
                    return
                }
                switch await refresh() {
                case .refreshed: await retryPending(refreshed: true)
                case .unreachable: break
                case .rejected: signOut()
                }
                return
            } catch {
                return
            }
        }
    }
}

enum TrackingError: LocalizedError {
    case noToken(TrackingService)
    var errorDescription: String? {
        switch self { case .noToken(let service): "\(service.name) didn't return a sign-in token." }
    }
}

/// Both tracking services; every caller that records or retries goes through here.
@MainActor
@Observable
final class Trackers {
    let aniList: TrackingController
    let mal: TrackingController
    var all: [TrackingController] { [aniList, mal] }

    init(defaults: UserDefaults = .standard) {
        aniList = TrackingController(.aniList, defaults: defaults)
        mal = TrackingController(.mal, defaults: defaults)
    }

    func isLinked(series: String) -> Bool { all.contains { $0.link(series: series) != nil } }

    /// A series' source now gives it another title: its links follow, so the page and the reader still find them.
    func copyLinks(from old: String, to new: String) {
        for controller in all { controller.copyLink(from: old, to: new) }
    }

    /// Links from a backup, by series name. Each service links only the series not linked to it yet, so a link made
    /// here is never replaced. Returns how many series gained a link.
    @discardableResult
    func adopt(_ links: [String: [MihonTrackerLink]]) -> Int {
        var byService: [MihonTrackerLink.Service: [String: TrackerEntry]] = [:]
        for (series, entries) in links {
            for link in entries {
                byService[link.service, default: [:]][series] = TrackerEntry(id: link.id, title: link.title, totalChapters: link.totalChapters)
            }
        }
        let linked = aniList.adopt(byService[.aniList] ?? [:]).union(mal.adopt(byService[.myAnimeList] ?? [:]))
        return linked.count
    }

    func recordFinished(title: String, series: String) async {
        for controller in all { await controller.recordFinished(title: title, series: series) }
    }

    func retryPending() async {
        for controller in all { await controller.retryPending() }
    }
}
