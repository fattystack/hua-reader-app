import Foundation
import Testing
@testable import Reader

@Suite struct WebCheckTests {
    @Test func packagesDoNotShareCookiesOrTheAppJar() throws {
        let url = try #require(URL(string: "https://webcheck-test.example/"))
        let cookie = try #require(HTTPCookie(properties: [.name: "cf_clearance", .value: "ok", .domain: ".webcheck-test.example", .path: "/"]))
        let a = "pkg.a.\(UUID().uuidString)"
        let b = "pkg.b.\(UUID().uuidString)"
        let jarA = WebCheck.jar(for: a)
        jarA.setCookie(cookie)
        defer { jarA.deleteCookie(cookie) }
        let sessionA = WebCheck.session(for: a)
        let sessionB = WebCheck.session(for: b)
        let storeA = try #require(sessionA.configuration.httpCookieStorage)
        let storeB = try #require(sessionB.configuration.httpCookieStorage)
        #expect(storeA !== HTTPCookieStorage.shared)
        #expect(storeA !== storeB)
        #expect(storeA.cookies(for: url)?.contains { $0.name == "cf_clearance" } == true)
        #expect(storeB.cookies(for: url)?.contains { $0.name == "cf_clearance" } != true)
        #expect(sessionA.configuration.httpAdditionalHeaders?["User-Agent"] as? String == WebCheck.userAgent)
        #expect(WebCheck.dataStoreIdentifier(for: a) != WebCheck.dataStoreIdentifier(for: b))
        #expect(WebCheck.dataStoreIdentifier(for: a) == WebCheck.dataStoreIdentifier(for: a))
    }

    /// A site can't bounce a source's request onto this device or the local network; elsewhere redirects still work.
    @Test func sourcesAreNotRedirectedOntoTheLocalNetwork() async throws {
        let session = WebCheck.session(for: "pkg.redirect.\(UUID().uuidString)")
        let redirects = try #require(session.delegate as? LocalRedirectGuard)
        let from = try #require(URL(string: "https://site.example/a"))
        let task = session.dataTask(with: from)
        defer { task.cancel() }
        let response = try #require(HTTPURLResponse(url: from, statusCode: 302, httpVersion: nil, headerFields: nil))
        for local in ["http://192.168.1.1/", "http://10.0.0.2:8080/", "http://localhost:25600/", "http://127.0.0.1/", "http://nas.local/"] {
            let request = URLRequest(url: try #require(URL(string: local)))
            #expect(await redirects.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: request) == nil, "\(local)")
        }
        let away = URLRequest(url: try #require(URL(string: "https://cdn.example/b")))
        #expect(await redirects.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: away) == away)
    }
}
