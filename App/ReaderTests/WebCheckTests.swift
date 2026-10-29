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
}
