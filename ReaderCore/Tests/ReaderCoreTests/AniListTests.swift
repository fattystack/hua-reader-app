import XCTest
@testable import ReaderCore

final class AniListTests: XCTestCase {
    private func json(_ text: String) -> Data { Data(text.utf8) }

    func testSearchDecoding() throws {
        let data = json(#"{"data":{"Page":{"media":[{"id":30013,"title":{"userPreferred":"One Piece"},"coverImage":{"large":"https://x.test/c.jpg"},"chapters":null}]}}}"#)
        let entries = try AniList.parseSearch(data)
        XCTAssertEqual(entries, [TrackerEntry(id: 30013, title: "One Piece", coverURL: URL(string: "https://x.test/c.jpg"))])
    }

    func testSearchDecodesFormat() throws {
        let data = json(#"{"data":{"Page":{"media":[{"id":1,"title":{"userPreferred":"A"},"coverImage":null,"chapters":null,"format":"NOVEL"},{"id":2,"title":{"userPreferred":"B"},"coverImage":null,"chapters":12,"format":"ONE_SHOT"}]}}}"#)
        XCTAssertEqual(try AniList.parseSearch(data).map(\.format), [.novel, .manga])
    }

    func testSearchRequestShape() throws {
        func variables(_ request: URLRequest) throws -> [String: Any] {
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(body["query"] as? String, AniList.searchQuery)
            return try XCTUnwrap(body["variables"] as? [String: Any])
        }
        let manga = try variables(AniList.searchRequest(title: "one piece", token: "tok"))
        XCTAssertEqual(manga["search"] as? String, "one piece")
        XCTAssertNil(manga["format"], "a manga search leaves the format filter out so novels still show up")
        let novels = try variables(AniList.searchRequest(title: "overlord", novels: true, token: "tok"))
        XCTAssertEqual(novels["search"] as? String, "overlord")
        XCTAssertEqual(novels["format"] as? [String], ["NOVEL"])
        XCTAssertTrue(AniList.searchQuery.contains("format_in: $format"))
        XCTAssertTrue(AniList.mediaFields.contains("format"))
    }

    func testEntryDecodingAndMissing() throws {
        let data = json(#"{"data":{"MediaList":{"status":"REPEATING","progress":12,"score":8,"media":{"id":1,"title":{"userPreferred":"A"},"coverImage":null,"chapters":50}}}}"#)
        let entry = try XCTUnwrap(AniList.parseEntry(data, key: "MediaList"))
        XCTAssertEqual(entry.status, .rereading)
        XCTAssertEqual(entry.progress, 12)
        XCTAssertEqual(entry.totalChapters, 50)
        XCTAssertNil(try AniList.parseEntry(json(#"{"data":{"MediaList":null}}"#), key: "MediaList"))
    }

    func testRequestShape() throws {
        let request = AniList.saveRequest(id: 7, chaptersRead: 3, status: .onHold, score: nil, token: "tok")
        XCTAssertEqual(request.url?.absoluteString, "https://graphql.anilist.co")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
        let vars = try XCTUnwrap(body["variables"] as? [String: Any])
        XCTAssertEqual(vars["status"] as? String, "PAUSED")
        XCTAssertEqual(vars["progress"] as? Int, 3)
        XCTAssertNil(vars["score"])
    }

    func testErrors() {
        XCTAssertThrowsError(try AniList.checked(status: 401, retryAfter: nil, data: Data())) {
            XCTAssertEqual($0 as? TrackerError, .unauthorized)
        }
        XCTAssertThrowsError(try AniList.checked(status: 429, retryAfter: "60", data: Data())) {
            XCTAssertEqual($0 as? TrackerError, .rateLimited(retryAfter: 60))
        }
        XCTAssertThrowsError(try AniList.checked(status: 200, retryAfter: nil, data: json(#"{"errors":[{"message":"bad","status":400}],"data":null}"#))) {
            XCTAssertEqual($0 as? TrackerError, .graphQL(["bad"]))
        }
        XCTAssertThrowsError(try AniList.checked(status: 400, retryAfter: nil, data: json(#"{"errors":[{"message":"Invalid token","status":401}]}"#))) {
            XCTAssertEqual($0 as? TrackerError, .unauthorized)
        }
        XCTAssertThrowsError(try AniList.checked(status: 500, retryAfter: nil, data: Data())) {
            XCTAssertEqual($0 as? TrackerError, .http(500))
        }
    }

    func testSyncRule() {
        let planning = TrackerEntry(id: 1, title: "A", totalChapters: 10, status: .planning, progress: 4)
        XCTAssertNil(TrackerSync.change(remote: planning, chapter: 4))
        XCTAssertNil(TrackerSync.change(remote: planning, chapter: 2))
        XCTAssertEqual(TrackerSync.change(remote: planning, chapter: 5), .init(progress: 5, status: .reading))
        XCTAssertEqual(TrackerSync.change(remote: planning, chapter: 10), .init(progress: 10, status: .completed))
        var held = planning
        held.status = .onHold
        XCTAssertEqual(TrackerSync.change(remote: held, chapter: 5)?.status, .onHold)
        XCTAssertEqual(TrackerSync.change(remote: nil, chapter: 1), .init(progress: 1, status: .reading))
    }

    func testAuthURLs() throws {
        XCTAssertEqual(AniListAuth.authorizeURL(clientID: "123")?.absoluteString,
                       "https://anilist.co/api/v2/oauth/authorize?client_id=123&response_type=token")
        let redirect = try XCTUnwrap(URL(string: "reader://anilist#access_token=abc.def&token_type=Bearer&expires_in=31536000"))
        let parsed = try XCTUnwrap(AniListAuth.parseToken(from: redirect))
        XCTAssertEqual(parsed.token, "abc.def")
        XCTAssertEqual(parsed.expiresIn, 31536000)
        XCTAssertNil(AniListAuth.parseToken(from: URL(string: "reader://anilist#error=access_denied")!))
        XCTAssertNil(AniListAuth.parseToken(from: URL(string: "reader://anilist")!))
    }
}
