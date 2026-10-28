import Foundation
import Testing
@testable import Reader

@Suite struct WebCheckTests {
    private final class Box: @unchecked Sendable { var calls = 0, presented = 0 }

    private func run(_ responses: [Bool], passes: Bool = true) async throws -> (Bool, Box) {
        let box = Box()
        let result = try await WebCheck.run({ box.calls += 1; return responses[min(box.calls, responses.count) - 1] },
                                            isChallenge: { $0 }, present: { box.presented += 1; return passes })
        return (result, box)
    }

    @Test func noChallengeNoSheet() async throws {
        let (_, box) = try await run([false])
        #expect(box.calls == 1 && box.presented == 0)
    }

    @Test func challengeThenRetrySucceeds() async throws {
        let (result, box) = try await run([true, false])
        #expect(!result && box.calls == 2 && box.presented == 1)
    }

    @Test func stillChallengedThrows() async {
        let box = Box()
        await #expect(throws: WebCheck.Failure.self) {
            _ = try await WebCheck.run({ box.calls += 1; return true }, isChallenge: { $0 }, present: { box.presented += 1; return true })
        }
        #expect(box.calls == 2 && box.presented == 1)
    }

    @Test func dismissedWithoutPassingDoesNotRetry() async {
        let box = Box()
        await #expect(throws: WebCheck.Failure.self) {
            _ = try await WebCheck.run({ box.calls += 1; return true }, isChallenge: { $0 }, present: { false })
        }
        #expect(box.calls == 1)
    }

    @Test func clearanceCookieMatchesDomain() throws {
        func cookie(_ name: String, _ domain: String) throws -> HTTPCookie {
            try #require(HTTPCookie(properties: [.name: name, .value: "v", .domain: domain, .path: "/"]))
        }
        let all = [try cookie("cf_clearance", ".example.com"), try cookie("a", "example.com"), try cookie("b", "other.com")]
        // The host-only "a" cookie belongs to example.com alone.
        #expect(WebCheck.cleared(all, host: "www.example.com")?.count == 1)
        #expect(WebCheck.cleared(all, host: "Example.com")?.count == 2)
        #expect(WebCheck.cleared(all, host: "other.com") == nil)
        #expect(WebCheck.cleared(all, host: "notexample.com") == nil)
    }

    @Test func passedCheckCookiesReachTheEngineSession() throws {
        let url = try #require(URL(string: "https://webcheck-test.example/"))
        let cookie = try #require(HTTPCookie(properties: [.name: "cf_clearance", .value: "ok", .domain: ".webcheck-test.example", .path: "/"]))
        WebCheck.cookies.setCookie(cookie)
        defer { WebCheck.cookies.deleteCookie(cookie) }
        let store = try #require(engineSession.configuration.httpCookieStorage)
        #expect(store !== HTTPCookieStorage.shared)
        #expect(store.cookies(for: url)?.contains { $0.name == "cf_clearance" } == true)
        #expect(engineSession.configuration.httpAdditionalHeaders?["User-Agent"] as? String == WebCheck.userAgent)
    }
}
