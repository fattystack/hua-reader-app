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

    @Test func browserUsesSafariUnlessASafariAgentIsBound() {
        let safari = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        let other = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        let chromeAndroid = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36"
        let chromeDesktop = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"
        let chromeIOS = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/130.0 Mobile/15E148 Safari/604.1"
        // A source's Chrome agent, bound by an earlier check, is not carried into WebKit.
        #expect(EngineUserAgent.forBrowser(bound: chromeAndroid, fallback: safari) == safari)
        #expect(EngineUserAgent.forBrowser(bound: chromeDesktop, fallback: safari) == safari)
        #expect(EngineUserAgent.forBrowser(bound: chromeIOS, fallback: safari) == safari)
        #expect(EngineUserAgent.forBrowser(bound: nil, fallback: safari) == safari)
        // A Safari agent already bound keeps its clearance.
        #expect(EngineUserAgent.forBrowser(bound: other, fallback: safari) == other)
    }

    @Test func clientHintsDropWhenTheAgentIsReplaced() {
        #expect(!EngineUserAgent.keepsHeader("sec-ch-ua", agentReplaced: true))
        #expect(!EngineUserAgent.keepsHeader("Sec-CH-UA-Platform", agentReplaced: true))
        #expect(EngineUserAgent.keepsHeader("Sec-CH-UA", agentReplaced: false))
        #expect(EngineUserAgent.keepsHeader("Referer", agentReplaced: true))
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

    @Test func concurrentPackagesKeepTheirOwnChallenges() async {
        let challenged = EngineCallTrace()
        let fine = EngineCallTrace()
        let blocked = URL(string: "https://blocked.example/a")!
        let results = await withTaskGroup(of: URL?.self) { group in
            group.addTask {
                challenged.begin()
                challenged.note(blocked)
                try? await Task.sleep(for: .milliseconds(30))
                // The other package starting its call must not wipe this one.
                return EngineCallResult.botCheckURL(callFailed: true, challenge: challenged.take())
            }
            group.addTask {
                fine.begin()
                try? await Task.sleep(for: .milliseconds(10))
                return EngineCallResult.botCheckURL(callFailed: false, challenge: fine.take())
            }
            var found: [URL?] = []
            for await value in group { found.append(value) }
            return found
        }
        #expect(results.contains(blocked))
        #expect(results.contains(nil))
        #expect(results.count == 2)
    }

    @Test func beginOnOnePackageDoesNotClearAnother() {
        let a = EngineCallTrace()
        let b = EngineCallTrace()
        let url = URL(string: "https://a.example/")!
        a.begin()
        a.note(url)
        b.begin()
        #expect(a.take() == url)
        #expect(b.take() == nil)
    }

    @Test func onlyAMissingConnectionIsOffline() {
        #expect(EngineOffline.isPhoneOffline(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet))
        #expect(EngineOffline.isPhoneOffline(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost))
        #expect(EngineOffline.isPhoneOffline(domain: NSURLErrorDomain, code: NSURLErrorDataNotAllowed))
        // A site that is down, refuses connections, has no DNS record, fails TLS or times out: the phone is online.
        for code in [NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorTimedOut,
                     NSURLErrorSecureConnectionFailed, NSURLErrorBadServerResponse] {
            #expect(!EngineOffline.isPhoneOffline(domain: NSURLErrorDomain, code: code))
        }
        #expect(!EngineOffline.isPhoneOffline(domain: "other", code: NSURLErrorNotConnectedToInternet))
    }

    @Test func offlineNoteBelongsToOneCall() {
        let trace = EngineCallTrace()
        trace.begin()
        trace.noteOffline()
        #expect(trace.takeOffline())
        #expect(!trace.takeOffline())
        trace.noteOffline()
        trace.begin()
        #expect(!trace.takeOffline())
    }

    @Test func recoveredCallIsNotABotCheck() {
        let url = URL(string: "https://a.example/page")!
        #expect(EngineCallResult.botCheckURL(callFailed: false, challenge: url) == nil)
        #expect(EngineCallResult.botCheckURL(callFailed: true, challenge: url) == url)
        #expect(EngineCallResult.botCheckURL(callFailed: true, challenge: nil) == nil)
    }

    @Test func cookieDomainMatchesTheOpenerHostOnly() throws {
        let all = [
            try cookie("cf_clearance", ".example.com"),
            try cookie("__cf_bm", "www.example.com"),
            try cookie("SID", "accounts.google.com"),
            try cookie("foo", "foo.github.io"),
            try cookie("bar", ".bar.github.io"),
        ]
        #expect(EngineCookies.forHost("www.example.com", in: all).map(\.name) == ["cf_clearance", "__cf_bm"])
        #expect(EngineCookies.forHost("foo.github.io", in: all).map(\.name) == ["foo"])
        #expect(EngineCookies.forHost("bar.github.io", in: all).map(\.name) == ["bar"])
        #expect(EngineCookies.forHost("other.github.io", in: all).isEmpty)
    }

    @Test func expiredClearanceIsDropped() throws {
        let stale = EngineCookieRecord(
            name: "cf_clearance", value: "old", domain: ".example.com", path: "/",
            expires: Date(timeIntervalSinceNow: -60), secure: true
        )
        let archive = EngineCookieArchive(cookies: [stale], userAgents: ["example.com": "BrowserUA"]).valid()
        #expect(archive.cookies.isEmpty)
        #expect(archive.userAgents["example.com"] == "BrowserUA")

        let session = EngineCookieRecord(
            name: "login", value: "now", domain: ".example.com", path: "/", expires: nil, secure: true
        )
        let lasting = EngineCookieRecord(
            name: "cf_clearance", value: "ok", domain: ".example.com", path: "/",
            expires: Date(timeIntervalSinceNow: 3_600), secure: true
        )
        let kept = EngineCookieArchive(cookies: [session, lasting], userAgents: [:]).valid()
        #expect(kept.cookies.map(\.name) == ["cf_clearance"])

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
