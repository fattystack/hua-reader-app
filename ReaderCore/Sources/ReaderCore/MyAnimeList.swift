import Foundation

/// MyAnimeList OAuth 2 (authorization code + PKCE). MAL only supports `code_challenge_method=plain`,
/// so the challenge equals the verifier. All builders and parsers are pure.
public enum MALAuth {
    static let authorizeEndpoint = "https://myanimelist.net/v1/oauth2/authorize"
    static let tokenEndpoint = URL(string: "https://myanimelist.net/v1/oauth2/token")!

    public struct Token: Equatable, Sendable {
        public var accessToken: String
        public var refreshToken: String
        public var expiresIn: TimeInterval
    }

    /// A random PKCE verifier (MAL wants 43-128 characters from the unreserved set).
    public static func makeVerifier(length: Int = 64) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<min(max(length, 43), 128)).map { _ in alphabet.randomElement()! })
    }

    public static func authorizeURL(clientID: String, codeVerifier: String, state: String) -> URL? {
        var parts = URLComponents(string: authorizeEndpoint)
        parts?.queryItems = [
            .init(name: "response_type", value: "code"), .init(name: "client_id", value: clientID),
            .init(name: "code_challenge", value: codeVerifier), .init(name: "code_challenge_method", value: "plain"),
            .init(name: "state", value: state),
        ]
        return parts?.url
    }

    /// The authorization code from the redirect, or nil on an error response, a missing code or a state mismatch.
    public static func parseCode(from redirect: URL, expectedState: String) -> String? {
        let items = URLComponents(url: redirect, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("error") == nil, value("state") == expectedState, let code = value("code"), !code.isEmpty else { return nil }
        return code
    }

    public static func tokenRequest(clientID: String, code: String, codeVerifier: String) -> URLRequest {
        form([("grant_type", "authorization_code"), ("client_id", clientID), ("code", code), ("code_verifier", codeVerifier)],
             url: tokenEndpoint, method: "POST")
    }

    public static func refreshRequest(clientID: String, refreshToken: String) -> URLRequest {
        form([("grant_type", "refresh_token"), ("client_id", clientID), ("refresh_token", refreshToken)],
             url: tokenEndpoint, method: "POST")
    }

    public static func parseToken(_ data: Data) -> Token? {
        struct Body: Decodable { var access_token: String; var refresh_token: String; var expires_in: Double }
        return (try? JSONDecoder().decode(Body.self, from: data)).map {
            Token(accessToken: $0.access_token, refreshToken: $0.refresh_token, expiresIn: $0.expires_in)
        }
    }

    static func form(_ fields: [(String, String)], url: URL, method: String) -> URLRequest {
        var parts = URLComponents()
        parts.queryItems = fields.map { .init(name: $0.0, value: $0.1) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = parts.percentEncodedQuery.map { Data($0.utf8) }
        return request
    }
}

/// MAL API v2 client. Building requests and parsing responses are pure; only `send` touches the network.
public struct MyAnimeList: Tracker {
    static let base = "https://api.myanimelist.net/v2"
    static let fields = "num_chapters,main_picture"
    /// MAL's search cannot filter on format, so novel searches ask for `media_type` and sort by it instead.
    static let novelFields = "\(fields),media_type"

    let token: String
    let session: URLSession

    public init(token: String, session: URLSession = .shared) {
        self.token = token
        self.session = session
    }

    // MARK: Tracker

    public func search(_ title: String) async throws -> [TrackerEntry] {
        try await search(title, novels: false)
    }

    public func search(_ title: String, novels: Bool) async throws -> [TrackerEntry] {
        try Self.parseSearch(try await send(Self.searchRequest(title: title, novels: novels, token: token)), novelsFirst: novels)
    }

    public func entry(id: Int) async throws -> TrackerEntry? {
        try Self.parseEntry(try await send(Self.entryRequest(id: id, token: token)))
    }

    public func update(id: Int, chaptersRead: Int, status: TrackerStatus, score: Double?) async throws -> TrackerEntry {
        _ = try await send(Self.updateRequest(id: id, chaptersRead: chaptersRead, status: status, score: score, token: token))
        // The PATCH reply carries only the list status, so re-read for the title and cover.
        guard let entry = try await entry(id: id) else { throw TrackerError.decoding }
        return entry
    }

    // MARK: Request builders

    static func authorized(_ url: URL?, token: String) -> URLRequest {
        var request = URLRequest(url: url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    static func searchRequest(title: String, novels: Bool = false, token: String) -> URLRequest {
        var parts = URLComponents(string: "\(base)/manga")
        parts?.queryItems = [.init(name: "q", value: title), .init(name: "limit", value: "10"),
                             .init(name: "fields", value: novels ? novelFields : fields)]
        return authorized(parts?.url, token: token)
    }

    static func entryRequest(id: Int, token: String) -> URLRequest {
        var parts = URLComponents(string: "\(base)/manga/\(id)")
        parts?.queryItems = [.init(name: "fields", value: "\(fields),my_list_status")]
        return authorized(parts?.url, token: token)
    }

    static func updateRequest(id: Int, chaptersRead: Int, status: TrackerStatus, score: Double?, token: String) -> URLRequest {
        var fields = [("num_chapters_read", String(chaptersRead)), ("status", status.mal),
                      ("is_rereading", status == .rereading ? "true" : "false")]
        if let score { fields.append(("score", String(min(max(Int(score.rounded()), 0), 10)))) }
        var request = MALAuth.form(fields, url: URL(string: "\(base)/manga/\(id)/my_list_status")!, method: "PATCH")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    // MARK: Response decoding

    static func checked(status: Int, retryAfter: String?, data: Data) throws -> Data {
        switch status {
        case 401: throw TrackerError.unauthorized
        case 429: throw TrackerError.rateLimited(retryAfter: retryAfter.flatMap(TimeInterval.init))
        case 200..<300: return data
        default: throw TrackerError.http(status)
        }
    }

    /// With `novelsFirst`, light novels move ahead of the other results; nothing is dropped and the order within each group is kept.
    static func parseSearch(_ data: Data, novelsFirst: Bool = false) throws -> [TrackerEntry] {
        struct Body: Decodable { struct Item: Decodable { var node: Node }; var data: [Item] }
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else { throw TrackerError.decoding }
        let entries = body.data.map { $0.node.entry }
        guard novelsFirst else { return entries }
        return entries.filter { $0.format == .novel } + entries.filter { $0.format != .novel }
    }

    /// nil when the series has no `my_list_status`, i.e. it is not on the user's list.
    static func parseEntry(_ data: Data) throws -> TrackerEntry? {
        guard let node = try? JSONDecoder().decode(Node.self, from: data) else { throw TrackerError.decoding }
        guard let list = node.my_list_status else { return nil }
        var entry = node.entry
        entry.status = list.status.flatMap { TrackerStatus(mal: $0, rereading: list.is_rereading ?? false) }
        entry.progress = list.num_chapters_read ?? 0
        entry.score = Double(list.score ?? 0)
        return entry
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TrackerError.decoding }
        return try Self.checked(status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"), data: data)
    }

    struct Node: Decodable {
        struct Picture: Decodable { var medium: String?; var large: String? }
        struct ListStatus: Decodable {
            var status: String?
            var score: Int?
            var num_chapters_read: Int?
            var is_rereading: Bool?
        }
        var id: Int
        var title: String?
        var main_picture: Picture?
        var num_chapters: Int?
        var media_type: String?
        var my_list_status: ListStatus?

        var entry: TrackerEntry {
            let cover = main_picture.flatMap { $0.large ?? $0.medium }
            // MAL reports 0 chapters while a series is ongoing.
            return TrackerEntry(id: id, title: title ?? "", coverURL: cover.flatMap(URL.init(string:)),
                                totalChapters: num_chapters.flatMap { $0 > 0 ? $0 : nil },
                                format: media_type.map { $0 == "light_novel" || $0 == "novel" ? .novel : .manga })
        }
    }
}

extension TrackerStatus {
    /// MAL has no rereading status: it is `reading` plus the `is_rereading` flag.
    var mal: String {
        switch self {
        case .reading, .rereading: "reading"
        case .completed: "completed"
        case .onHold: "on_hold"
        case .dropped: "dropped"
        case .planning: "plan_to_read"
        }
    }

    init?(mal: String, rereading: Bool) {
        switch mal {
        case "reading": self = rereading ? .rereading : .reading
        case "completed": self = .completed
        case "on_hold": self = .onHold
        case "dropped": self = .dropped
        case "plan_to_read": self = .planning
        default: return nil
        }
    }
}
