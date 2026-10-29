import Foundation
import ReaderCore

/// A signed-in Kavita reader API: the API key from the Keychain is traded for a JWT once, then used as a bearer token.
struct KavitaSession: Sendable {
    let api: KavitaAPI
    let token: String

    static func open(_ api: KavitaAPI, source: ServerSource) async throws -> KavitaSession {
        guard let key = Keychain.password(for: source.id) else { throw ServerError.unauthorized }
        var request = URLRequest(url: api.authenticate(apiKey: key))
        request.httpMethod = "POST"
        guard let token = KavitaAPI.token(from: try await run(request)) else {
            throw ServerError.network("This doesn’t look like a Kavita server.")
        }
        return KavitaSession(api: api, token: token)
    }

    /// The 0-based page the server last saw for the chapter.
    func startPage(chapter: Int) async throws -> Int {
        KavitaAPI.pageNum(from: try await Self.run(authorized(URLRequest(url: api.progress(chapter: chapter))))) ?? 0
    }

    func save(_ ids: KavitaIDs, index: Int, count: Int) async throws {
        guard Privacy.recordsProgress else { return } // incognito
        var request = URLRequest(url: api.saveProgress)
        request.httpMethod = "POST"
        request.httpBody = KavitaAPI.progressBody(ids, index: index, count: count)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        _ = try await Self.run(authorized(request))
    }

    private func authorized(_ request: URLRequest) -> URLRequest {
        var request = request
        // The JWT only ever goes to the saved Kavita origin.
        guard let url = request.url, shouldSendCredentials(server: api.base, to: url) else { return request }
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return request
    }

    private static func run(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            try ServerClient.check(response)
            return data
        } catch let error as ServerError {
            throw error
        } catch where LoadFailure.isCancellation(error) {
            throw error // not a network failure: callers tell it from one
        } catch {
            throw ServerError.network(error.localizedDescription)
        }
    }
}
