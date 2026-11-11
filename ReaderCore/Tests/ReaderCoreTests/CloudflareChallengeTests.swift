import Foundation
import Testing
@testable import ReaderCore

@Suite struct CloudflareChallengeTests {
    private func check(_ status: Int, _ headers: [String: String], _ body: String = "") -> Bool {
        CloudflareChallenge.isChallenge(status: status, headers: headers, body: Data(body.utf8))
    }

    @Test func mitigatedHeader() {
        #expect(check(403, ["Cf-Mitigated": "challenge"]))
        #expect(check(503, ["cf-mitigated": "challenge"]))
        #expect(!check(200, ["cf-mitigated": "challenge"]))
    }

    @Test func cloudflareBodyMarkers() {
        let page = "<title>Just a moment...</title>"
        #expect(check(403, ["Server": "cloudflare"], page))
        #expect(check(403, ["server": "Cloudflare"], "<script src=\"/cdn-cgi/challenge-platform/h/b\">"))
        #expect(!check(200, ["server": "cloudflare"], "<script>a.src='/cdn-cgi/challenge-platform/scripts/jsd/main.js'</script>"))
        #expect(check(503, ["server": "cloudflare"], "window._cf_chl_opt = {}"))
    }

    /// The site's own error page, with only Cloudflare's detection script on it: nothing to pass in the browser.
    @Test func detectionScriptOnAnErrorPageIsNotACheck() {
        let page = "<h1>Forbidden</h1><script>a.src='/cdn-cgi/challenge-platform/scripts/jsd/main.js'</script>"
        #expect(!check(403, ["server": "cloudflare"], page))
        #expect(!check(503, ["server": "cloudflare"], page))
        #expect(check(403, ["cf-mitigated": "challenge"], page))
    }

    @Test func ordinaryResponses() {
        #expect(!check(403, ["server": "cloudflare"], "Forbidden"))
        #expect(!check(200, ["server": "nginx"], "Just a moment..."))
        #expect(!check(200, [:], "challenge-platform"))
    }

    @Test func rateLimitTurnstileAndHyphenatedChallenge() {
        #expect(check(429, ["cf-mitigated": "challenge"]))
        #expect(check(429, ["Server": "cloudflare"], "<div class=\"cf-turnstile\" data-sitekey=\"x\"></div>"))
        #expect(check(403, ["server": "cloudflare"], "https://challenges.cloudflare.com/turnstile/v0/api.js"))
        #expect(check(503, ["server": "cloudflare"], "<title>Just a moment</title>"))
        #expect(check(403, ["server": "cloudflare"], "/cdn-cgi/challenge-platform/h/b/orchestrate/chl_page/v1?cf-chl=1"))
        #expect(!check(429, ["server": "cloudflare"], "slow down"))
        #expect(!check(429, ["server": "nginx"], "cf-turnstile"))
        #expect(!check(200, ["server": "cloudflare"], "<div class=\"cf-turnstile\"></div>"))
    }
}
