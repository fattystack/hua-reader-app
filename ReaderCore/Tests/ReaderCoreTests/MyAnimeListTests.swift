import XCTest
@testable import ReaderCore

final class MyAnimeListTests: XCTestCase {
    private func json(_ text: String) -> Data { Data(text.utf8) }
    private func body(_ request: URLRequest) -> String { String(decoding: request.httpBody ?? Data(), as: UTF8.self) }

    func testAuthorizeURL() {
        XCTAssertEqual(MALAuth.authorizeURL(clientID: "cid", codeVerifier: "ver", state: "st")?.absoluteString,
                       "https://myanimelist.net/v1/oauth2/authorize?response_type=code&client_id=cid&code_challenge=ver&code_challenge_method=plain&state=st")
        let verifier = MALAuth.makeVerifier()
        XCTAssertTrue((43...128).contains(verifier.count))
    }

    func testParseCode() throws {
        XCTAssertEqual(MALAuth.parseCode(from: try XCTUnwrap(URL(string: "reader://mal?code=abc&state=st")), expectedState: "st"), "abc")
        XCTAssertNil(MALAuth.parseCode(from: URL(string: "reader://mal?code=abc&state=other")!, expectedState: "st"))
        XCTAssertNil(MALAuth.parseCode(from: URL(string: "reader://mal?error=access_denied&state=st")!, expectedState: "st"))
        XCTAssertNil(MALAuth.parseCode(from: URL(string: "reader://mal?state=st")!, expectedState: "st"))
    }

    func testTokenRequestsAndParse() throws {
        let request = MALAuth.tokenRequest(clientID: "cid", code: "c/d", codeVerifier: "ver")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://myanimelist.net/v1/oauth2/token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        XCTAssertEqual(body(request), "grant_type=authorization_code&client_id=cid&code=c/d&code_verifier=ver")
        XCTAssertEqual(body(MALAuth.refreshRequest(clientID: "cid", refreshToken: "r")), "grant_type=refresh_token&client_id=cid&refresh_token=r")
        let token = MALAuth.parseToken(json(#"{"token_type":"Bearer","expires_in":2678400,"access_token":"a","refresh_token":"r"}"#))
        XCTAssertEqual(token, .init(accessToken: "a", refreshToken: "r", expiresIn: 2678400))
        XCTAssertNil(MALAuth.parseToken(json(#"{"error":"invalid_grant"}"#)))
    }

    func testSearchAndEntryParsing() throws {
        let search = json(#"{"data":[{"node":{"id":13,"title":"One Piece","main_picture":{"medium":"https://x.test/m.jpg","large":"https://x.test/l.jpg"},"num_chapters":0}}]}"#)
        XCTAssertEqual(try MyAnimeList.parseSearch(search),
                       [TrackerEntry(id: 13, title: "One Piece", coverURL: URL(string: "https://x.test/l.jpg"))])
        let listed = json(#"{"id":2,"title":"B","num_chapters":50,"my_list_status":{"status":"reading","score":8,"num_chapters_read":12,"is_rereading":true}}"#)
        let entry = try XCTUnwrap(MyAnimeList.parseEntry(listed))
        XCTAssertEqual(entry.status, .rereading)
        XCTAssertEqual([entry.totalChapters, entry.progress], [50, 12])
        XCTAssertEqual(entry.score, 8)
        XCTAssertNil(try MyAnimeList.parseEntry(json(#"{"id":2,"title":"B","num_chapters":50}"#)))
        XCTAssertThrowsError(try MyAnimeList.parseEntry(json("[]")))
    }

    func testNovelSearch() throws {
        let search = MyAnimeList.searchRequest(title: "overlord", novels: true, token: "tok")
        XCTAssertEqual(search.url?.absoluteString, "https://api.myanimelist.net/v2/manga?q=overlord&limit=10&fields=num_chapters,main_picture,media_type")
        let data = json(#"{"data":[{"node":{"id":1,"title":"Manga","media_type":"manga"}},{"node":{"id":2,"title":"LN","media_type":"light_novel"}},{"node":{"id":3,"title":"Untyped"}},{"node":{"id":4,"title":"Novel","media_type":"novel"}}]}"#)
        XCTAssertEqual(try MyAnimeList.parseSearch(data).map(\.id), [1, 2, 3, 4])
        XCTAssertEqual(try MyAnimeList.parseSearch(data).map(\.format), [.manga, .novel, nil, .novel])
        XCTAssertEqual(try MyAnimeList.parseSearch(data, novelsFirst: true).map(\.id), [2, 4, 1, 3])
    }

    func testRequests() throws {
        let search = MyAnimeList.searchRequest(title: "one piece", token: "tok")
        XCTAssertEqual(search.url?.absoluteString, "https://api.myanimelist.net/v2/manga?q=one%20piece&limit=10&fields=num_chapters,main_picture")
        XCTAssertEqual(search.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertEqual(MyAnimeList.entryRequest(id: 5, token: "t").url?.absoluteString,
                       "https://api.myanimelist.net/v2/manga/5?fields=num_chapters,main_picture,my_list_status")
        let update = MyAnimeList.updateRequest(id: 5, chaptersRead: 3, status: .rereading, score: 7.6, token: "tok")
        XCTAssertEqual(update.httpMethod, "PATCH")
        XCTAssertEqual(update.url?.absoluteString, "https://api.myanimelist.net/v2/manga/5/my_list_status")
        XCTAssertEqual(update.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertEqual(body(update), "num_chapters_read=3&status=reading&is_rereading=true&score=8")
        XCTAssertEqual(body(MyAnimeList.updateRequest(id: 5, chaptersRead: 1, status: .planning, score: nil, token: "t")),
                       "num_chapters_read=1&status=plan_to_read&is_rereading=false")
    }

    func testStatusMapping() {
        XCTAssertEqual(TrackerStatus.allCases.map(\.mal), ["reading", "completed", "on_hold", "dropped", "plan_to_read", "reading"])
        XCTAssertEqual(TrackerStatus(mal: "on_hold", rereading: false), .onHold)
        XCTAssertEqual(TrackerStatus(mal: "reading", rereading: true), .rereading)
        XCTAssertNil(TrackerStatus(mal: "bogus", rereading: false))
    }

    func testErrors() {
        XCTAssertThrowsError(try MyAnimeList.checked(status: 401, retryAfter: nil, data: Data())) { XCTAssertEqual($0 as? TrackerError, .unauthorized) }
        XCTAssertThrowsError(try MyAnimeList.checked(status: 429, retryAfter: "30", data: Data())) { XCTAssertEqual($0 as? TrackerError, .rateLimited(retryAfter: 30)) }
        XCTAssertThrowsError(try MyAnimeList.checked(status: 500, retryAfter: nil, data: Data())) { XCTAssertEqual($0 as? TrackerError, .http(500)) }
        XCTAssertNoThrow(try MyAnimeList.checked(status: 200, retryAfter: nil, data: Data()))
    }
}
