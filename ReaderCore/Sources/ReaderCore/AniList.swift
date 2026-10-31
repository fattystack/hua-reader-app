import Foundation

/// AniList OAuth (implicit grant): build the authorize URL, read the token from the redirect fragment.
public enum AniListAuth {
    public static func authorizeURL(clientID: String) -> URL? {
        var parts = URLComponents(string: "https://anilist.co/api/v2/oauth/authorize")
        parts?.queryItems = [.init(name: "client_id", value: clientID), .init(name: "response_type", value: "token")]
        return parts?.url
    }

    public static func parseToken(from redirect: URL) -> (token: String, expiresIn: TimeInterval)? {
        guard let fragment = URLComponents(url: redirect, resolvingAgainstBaseURL: false)?.fragment else { return nil }
        var query = URLComponents()
        query.query = fragment
        let items = query.queryItems ?? []
        guard let token = items.first(where: { $0.name == "access_token" })?.value, !token.isEmpty else { return nil }
        let seconds = items.first(where: { $0.name == "expires_in" })?.value.flatMap(TimeInterval.init) ?? 0
        return (token, seconds)
    }
}

/// GraphQL client for AniList. Building requests and parsing responses are pure; only `send` touches the network.
public struct AniList: Tracker {
    static let endpoint = URL(string: "https://graphql.anilist.co")!
    static let mediaFields = "id title { userPreferred } coverImage { large } chapters format"
    /// Light novels are type MANGA with format NOVEL. `$format` left out of the variables means no format filter.
    static let searchQuery = "query($search: String, $format: [MediaFormat]) { Page(perPage: 10) { media(search: $search, type: MANGA, format_in: $format) { \(mediaFields) } } }"
    static let entryQuery = "query($id: Int) { MediaList(mediaId: $id, type: MANGA) { status progress score(format: POINT_10) media { \(mediaFields) } } }"
    static let saveMutation = "mutation($id: Int, $status: MediaListStatus, $progress: Int, $score: Float) { SaveMediaListEntry(mediaId: $id, status: $status, progress: $progress, score: $score) { status progress score(format: POINT_10) media { \(mediaFields) } } }"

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
        try Self.parseSearch(try await send(Self.searchRequest(title: title, novels: novels, token: token)))
    }

    public func entry(id: Int) async throws -> TrackerEntry? {
        do {
            return try Self.parseEntry(try await send(Self.entryRequest(id: id, token: token)), key: "MediaList")
        } catch TrackerError.graphQL(let messages) where messages == ["Not Found."] {
            return nil // AniList reports a series missing from the user's list as a 404 error
        }
    }

    public func update(id: Int, chaptersRead: Int, status: TrackerStatus, score: Double?) async throws -> TrackerEntry {
        let request = Self.saveRequest(id: id, chaptersRead: chaptersRead, status: status, score: score, token: token)
        guard let entry = try Self.parseEntry(try await send(request), key: "SaveMediaListEntry") else { throw TrackerError.decoding }
        return entry
    }

    // MARK: Request builders

    static func request(query: String, variables: [String: Any], token: String) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        return request
    }

    static func searchRequest(title: String, novels: Bool = false, token: String) -> URLRequest {
        var variables: [String: Any] = ["search": title]
        if novels { variables["format"] = ["NOVEL"] }
        return request(query: searchQuery, variables: variables, token: token)
    }

    static func entryRequest(id: Int, token: String) -> URLRequest {
        request(query: entryQuery, variables: ["id": id], token: token)
    }

    static func saveRequest(id: Int, chaptersRead: Int, status: TrackerStatus, score: Double?, token: String) -> URLRequest {
        var variables: [String: Any] = ["id": id, "progress": chaptersRead, "status": status.anilist]
        if let score { variables["score"] = score }
        return request(query: saveMutation, variables: variables, token: token)
    }

    // MARK: Response decoding

    /// Maps HTTP failures and GraphQL `errors` to typed errors; returns the body when it is a success.
    static func checked(status: Int, retryAfter: String?, data: Data) throws -> Data {
        switch status {
        case 401: throw TrackerError.unauthorized
        case 429: throw TrackerError.rateLimited(retryAfter: retryAfter.flatMap(TimeInterval.init))
        default: break
        }
        if let errors = try? JSONDecoder().decode(Envelope<Empty>.self, from: data).errors, !errors.isEmpty {
            if errors.contains(where: { $0.status == 401 }) { throw TrackerError.unauthorized }
            throw TrackerError.graphQL(errors.map(\.message))
        }
        guard (200..<300).contains(status) else { throw TrackerError.http(status) }
        return data
    }

    static func parseSearch(_ data: Data) throws -> [TrackerEntry] {
        struct Body: Decodable { struct P: Decodable { var media: [Media] }; var Page: P }
        guard let body = try? JSONDecoder().decode(Envelope<Body>.self, from: data).data else { throw TrackerError.decoding }
        return body.Page.media.map { $0.entry }
    }

    static func parseEntry(_ data: Data, key: String) throws -> TrackerEntry? {
        guard let object = try? JSONDecoder().decode(Envelope<[String: ListEntry?]>.self, from: data).data,
              let item = object[key] else { throw TrackerError.decoding }
        return item?.entry
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TrackerError.decoding }
        return try Self.checked(status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"), data: data)
    }

    private struct Empty: Decodable {}
    private struct Envelope<T: Decodable>: Decodable {
        struct Err: Decodable { var message: String; var status: Int? }
        var data: T?
        var errors: [Err]?
    }

    struct Media: Decodable {
        struct Title: Decodable { var userPreferred: String? }
        struct Cover: Decodable { var large: String? }
        var id: Int
        var title: Title?
        var coverImage: Cover?
        var chapters: Int?
        var format: String?

        var entry: TrackerEntry {
            TrackerEntry(id: id, title: title?.userPreferred ?? "", coverURL: coverImage?.large.flatMap(URL.init(string:)),
                         totalChapters: chapters, format: format.map { $0 == "NOVEL" ? .novel : .manga })
        }
    }

    struct ListEntry: Decodable {
        var status: String?
        var progress: Int?
        var score: Double?
        var media: Media

        var entry: TrackerEntry {
            var entry = media.entry
            entry.status = status.flatMap(TrackerStatus.init(anilist:))
            entry.progress = progress ?? 0
            entry.score = score ?? 0
            return entry
        }
    }
}

extension TrackerStatus {
    var anilist: String {
        switch self {
        case .reading: "CURRENT"
        case .completed: "COMPLETED"
        case .onHold: "PAUSED"
        case .dropped: "DROPPED"
        case .planning: "PLANNING"
        case .rereading: "REPEATING"
        }
    }

    init?(anilist: String) {
        guard let match = Self.allCases.first(where: { $0.anilist == anilist }) else { return nil }
        self = match
    }
}
