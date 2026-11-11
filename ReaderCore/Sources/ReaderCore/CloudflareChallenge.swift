import Foundation

/// Spots Cloudflare's interstitial ("Just a moment...") so the app can ask for a web check instead of failing.
public enum CloudflareChallenge {
    /// Lowercased fragments of a challenge page. "Just a moment" covers the usual title; Turnstile is the widget script.
    /// Not bare "challenge-platform": Cloudflare puts its bot-detection script (`challenge-platform/scripts/jsd`) on
    /// ordinary 403 and 503 pages too, and calling those a check sent the reader to a browser with nothing to pass,
    /// so the message never went away. The challenge itself loads from `challenge-platform/h/`.
    private static let markers = [
        "challenge-platform/h/", "cf_chl_", "cf-chl", "just a moment",
        "cf-turnstile", "challenges.cloudflare.com/turnstile",
    ]

    public static func isChallenge(status: Int, headers: [String: String], body: Data) -> Bool {
        let h = Dictionary(headers.map { ($0.key.lowercased(), $0.value.lowercased()) }, uniquingKeysWith: { a, _ in a })
        // Ordinary 200 pages can carry Cloudflare's bot-detection script, so only error pages count.
        guard [403, 429, 503].contains(status) else { return false }
        if h["cf-mitigated"] == "challenge" { return true }
        guard h["server"] == "cloudflare" else { return false }
        // shortcut: only the first 64 KB is scanned, challenge pages are small; raise it if markers move later.
        let text = String(decoding: body.prefix(65_536), as: UTF8.self).lowercased()
        return markers.contains { text.contains($0) }
    }
}
