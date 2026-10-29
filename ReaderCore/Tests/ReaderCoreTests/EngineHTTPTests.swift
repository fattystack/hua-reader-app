import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import ReaderCore

@Suite struct EngineHTTPTests {
    private func cookie(_ name: String, _ domain: String, expires: Date? = nil) throws -> HTTPCookie {
        var props: [HTTPCookiePropertyKey: Any] = [.name: name, .value: "v", .domain: domain, .path: "/"]
        if let expires { props[.expires] = expires }
        return try #require(HTTPCookie(properties: props))
    }

    @Test func userAgentBoundToTheHostWins() {
        #expect(EngineUserAgent.choose(bound: "Browser", suggested: "Source", fallback: "Default") == "Browser")
        #expect(EngineUserAgent.choose(bound: nil, suggested: "Source", fallback: "Default") == "Source")
        #expect(EngineUserAgent.choose(bound: "", suggested: nil, fallback: "Default") == "Default")
    }

    @Test func domainCookiesIncludeClearanceAndBotManagement() throws {
        let all = [
            try cookie("cf_clearance", ".example.com"),
            try cookie("__cf_bm", ".example.com"),
            try cookie("session", "example.com"),
            try cookie("other", "other.com"),
        ]
        #expect(EngineCookies.forHost("www.example.com", in: all).map(\.name) == ["cf_clearance", "__cf_bm"])
        let exact = EngineCookies.forHost("Example.com", in: all).map(\.name)
        #expect(exact == ["cf_clearance", "__cf_bm", "session"])
        #expect(EngineCookies.forHost("other.com", in: all).map(\.name) == ["other"])
        #expect(EngineCookies.forHost("notexample.com", in: all).isEmpty)
    }

    @Test func transferIntoTheEngineStoreAndRoundTrip() throws {
        let url = try #require(URL(string: "https://www.example.com/manga"))
        let future = Date(timeIntervalSinceNow: 3_600)
        let incoming = [
            try cookie("cf_clearance", ".example.com", expires: future),
            try cookie("__cf_bm", ".example.com", expires: future),
            try cookie("other", "other.com", expires: future),
        ]
        let picked = EngineCookies.forHost("www.example.com", in: incoming).compactMap(EngineCookieRecord.init)
        let storage = URLSessionConfiguration.ephemeral.httpCookieStorage!
        EngineCookies.install(picked, into: storage)
        let names = Set(storage.cookies(for: url)?.map(\.name) ?? [])
        #expect(names == ["cf_clearance", "__cf_bm"])

        let archive = EngineCookieArchive(cookies: picked, userAgents: ["www.example.com": "BrowserUA"])
        let restored = try EngineCookieArchive.decode(archive.encode())
        #expect(restored.userAgents["www.example.com"] == "BrowserUA")
        #expect(restored.cookies.map(\.name) == ["cf_clearance", "__cf_bm"])

        let again = URLSessionConfiguration.ephemeral.httpCookieStorage!
        EngineCookies.install(restored.cookies, into: again)
        let round = Set(again.cookies(for: url)?.map(\.name) ?? [])
        #expect(round == ["cf_clearance", "__cf_bm"])
        let clearance = try #require(again.cookies(for: url)?.first { $0.name == "cf_clearance" })
        #expect(clearance.value == "v")
    }

    @Test func expiredClearanceIsDropped() throws {
        let stale = EngineCookieRecord(
            name: "cf_clearance", value: "old", domain: ".example.com", path: "/",
            expires: Date(timeIntervalSinceNow: -60), secure: true
        )
        let archive = EngineCookieArchive(cookies: [stale], userAgents: ["example.com": "BrowserUA"]).valid()
        #expect(archive.cookies.isEmpty)
        #expect(archive.userAgents["example.com"] == "BrowserUA")

        let storage = URLSessionConfiguration.ephemeral.httpCookieStorage!
        EngineCookies.install([stale], into: storage)
        let url = try #require(URL(string: "https://example.com/"))
        #expect(storage.cookies(for: url)?.contains { $0.name == "cf_clearance" } != true)
    }

    @Test func sourcePageURL() throws {
        let root = try #require(SourceLinks.page(base: "https://ex.com", path: nil))
        #expect(root.absoluteString == "https://ex.com")
        let manga = try #require(SourceLinks.page(base: "https://ex.com", path: "/manga/a"))
        #expect(manga.absoluteString == "https://ex.com/manga/a")
        let nested = try #require(SourceLinks.page(base: "https://ex.com/app", path: "manga"))
        #expect(nested.absoluteString == "https://ex.com/app/manga")
        let absolute = try #require(SourceLinks.page(base: "https://ex.com", path: "https://other.test/a"))
        #expect(absolute.absoluteString == "https://other.test/a")
        #expect(SourceLinks.page(base: "", path: "javascript:alert(1)") == nil)
        #expect(SourceLinks.page(base: "ftp://ex.com", path: "/a") == nil)
        #expect(SourceLinks.page(base: "https://ex.com", path: "//evil.test/a") == nil)
    }
}
