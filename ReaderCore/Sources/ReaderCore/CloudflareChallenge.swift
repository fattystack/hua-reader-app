import Foundation

/// Spots Cloudflare's interstitial ("Just a moment...") so the app can ask for a web check instead of failing.
public enum CloudflareChallenge {
    private static let markers = ["challenge-platform", "cf_chl_", "Just a moment..."]

    public static func isChallenge(status: Int, headers: [String: String], body: Data) -> Bool {
        let h = Dictionary(headers.map { ($0.key.lowercased(), $0.value.lowercased()) }, uniquingKeysWith: { a, _ in a })
        // Ordinary 200 pages can carry Cloudflare's bot-detection script, so only error pages count.
        guard [403, 503].contains(status) else { return false }
        if h["cf-mitigated"] == "challenge" { return true }
        guard h["server"] == "cloudflare" else { return false }
        // shortcut: only the first 64 KB is scanned, challenge pages are small; raise it if markers move later.
        let text = String(decoding: body.prefix(65_536), as: UTF8.self)
        return markers.contains { text.contains($0) }
    }
}
