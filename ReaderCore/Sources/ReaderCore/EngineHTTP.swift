import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Which user agent an engine request and the in-app browser must share.
/// Cloudflare ties a clearance cookie to the agent that earned it.
public enum EngineUserAgent {
    /// A user agent already bound to the host (the one the browser used) wins.
    /// Otherwise the source's own header, otherwise `fallback`.
    public static func choose(bound: String?, suggested: String?, fallback: String) -> String {
        if let bound, !bound.isEmpty { return bound }
        if let suggested, !suggested.isEmpty { return suggested }
        return fallback
    }

    /// The agent the in-app browser sends: `bound` when it is an iPhone or iPad Safari agent, otherwise `fallback`
    /// (the app's own Safari agent). The browser is WebKit on this device, and Cloudflare's check compares the agent
    /// with the engine it is running in: under a source's Chrome or Android agent the check never passes, or loops.
    /// Whatever this returns is then bound to the host, so engine requests send it with the clearance it earns.
    public static func forBrowser(bound: String?, fallback: String) -> String {
        guard let bound, isMobileSafari(bound) else { return fallback }
        return bound
    }

    /// An iPhone or iPad Safari agent: WebKit, and none of the other browsers' tokens.
    public static func isMobileSafari(_ agent: String) -> Bool {
        let lower = agent.lowercased()
        guard lower.contains("applewebkit"), lower.contains("iphone") || lower.contains("ipad") else { return false }
        let others = ["chrome", "chromium", "crios", "android", "firefox", "fxios", "edg", "opr/", "opios"]
        return !others.contains { lower.contains($0) }
    }

    /// Whether a source's request header goes out when its agent was replaced (by the one a check is bound to).
    /// Client hints (`Sec-CH-UA…`) describe the source's Chrome; next to a Safari agent they contradict it, and
    /// Cloudflare challenges the mismatch. Safari sends none.
    public static func keepsHeader(_ name: String, agentReplaced: Bool) -> Bool {
        !(agentReplaced && name.lowercased().hasPrefix("sec-ch-ua"))
    }
}

/// One engine call's challenge, kept apart from every other call.
/// Two packages searching at once each hold one of these, so a `begin` on one cannot wipe the other.
public final class EngineCallTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var challenge: URL?
    private var offline = false

    public init() {}

    public func begin() {
        lock.lock()
        challenge = nil
        offline = false
        lock.unlock()
    }

    /// Notes a request that failed because the phone has no connection (see `EngineOffline`).
    public func noteOffline() {
        lock.lock()
        offline = true
        lock.unlock()
    }

    /// True when a request in this call failed for lack of a connection, then forgets it.
    public func takeOffline() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let was = offline
        offline = false
        return was
    }

    /// Remembers the first challenge this call saw.
    public func note(_ url: URL) {
        lock.lock()
        if challenge == nil { challenge = url }
        lock.unlock()
    }

    /// The challenge for this call, then forgets it. Safe to call only on the worker that owns the call.
    public func take() -> URL? {
        lock.lock()
        defer { lock.unlock() }
        let url = challenge
        challenge = nil
        return url
    }
}

/// Which transport failures mean the phone itself has no connection. A site that is down, refuses the
/// connection, fails DNS or TLS, or times out is not offline: the bridge reports all of those as HTTP 0 too.
public enum EngineOffline {
    public static func isPhoneOffline(domain: String, code: Int) -> Bool {
        domain == NSURLErrorDomain
            && [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed].contains(code)
    }
}

/// Whether a finished engine call should surface a bot check.
public enum EngineCallResult {
    /// A challenge counts only when the call failed. A source that recovered (a mirror that answered) stays a success.
    public static func botCheckURL(callFailed: Bool, challenge: URL?) -> URL? {
        callFailed ? challenge : nil
    }
}

/// Cookies copied from the in-app browser into one package's jar.
public enum EngineCookies {
    /// A leading dot covers subdomains. Without one the cookie is host-only.
    public static func matches(domain: String, host: String) -> Bool {
        let host = host.lowercased()
        let domain = domain.lowercased()
        guard domain.hasPrefix(".") else { return host == domain }
        let bare = domain.dropFirst()
        return host == bare || host.hasSuffix(domain)
    }

    /// Cookies whose own domain matches `host`: a leading dot covers subdomains, otherwise the host must be exact.
    /// `foo.github.io` does not pick up a cookie set for `bar.github.io`.
    public static func forHost(_ host: String, in cookies: [HTTPCookie]) -> [HTTPCookie] {
        cookies.filter { matches(domain: $0.domain, host: host) }
    }

    /// Puts `records` into `storage`, skipping any that have already expired.
    public static func install(_ records: [EngineCookieRecord], into storage: HTTPCookieStorage, now: Date = Date()) {
        for record in records where record.expires.map({ $0 > now }) ?? true {
            if let cookie = record.makeCookie() { storage.setCookie(cookie) }
        }
    }
}

/// One cookie written to disk so a clearance survives relaunch until it expires.
public struct EngineCookieRecord: Codable, Equatable, Sendable {
    public var name: String
    public var value: String
    public var domain: String
    public var path: String
    public var expires: Date?
    public var secure: Bool

    public init(name: String, value: String, domain: String, path: String, expires: Date?, secure: Bool) {
        self.name = name
        self.value = value
        self.domain = domain
        self.path = path
        self.expires = expires
        self.secure = secure
    }

    public init?(_ cookie: HTTPCookie) {
        guard !cookie.name.isEmpty, !cookie.domain.isEmpty else { return nil }
        name = cookie.name
        value = cookie.value
        domain = cookie.domain
        path = cookie.path.isEmpty ? "/" : cookie.path
        expires = cookie.expiresDate
        secure = cookie.isSecure
    }

    public func makeCookie() -> HTTPCookie? {
        var props: [HTTPCookiePropertyKey: Any] = [
            .name: name, .value: value, .domain: domain, .path: path.isEmpty ? "/" : path,
        ]
        if let expires { props[.expires] = expires }
        if secure { props[.secure] = "TRUE" }
        return HTTPCookie(properties: props)
    }
}

/// The engine jar plus the user agent bound to each host, as stored between launches.
public struct EngineCookieArchive: Codable, Equatable, Sendable {
    public var cookies: [EngineCookieRecord]
    public var userAgents: [String: String]
    /// The package this file belongs to, so Clear cookies can find its web store after a relaunch.
    public var packageID: String?

    public init(cookies: [EngineCookieRecord], userAgents: [String: String], packageID: String? = nil) {
        self.cookies = cookies
        self.userAgents = userAgents
        self.packageID = packageID
    }

    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> EngineCookieArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(EngineCookieArchive.self, from: data)
    }

    /// What may be written to disk. Session cookies (no expiry) die with the process. Expired ones are dropped.
    /// The user agent stays, so the next check uses the same one.
    public func valid(at date: Date = Date()) -> EngineCookieArchive {
        EngineCookieArchive(
            cookies: cookies.filter { record in
                guard let expires = record.expires else { return false }
                return expires > date
            },
            userAgents: userAgents,
            packageID: packageID
        )
    }
}

/// Resolves the page the in-app browser should open for a source.
public enum SourceLinks {
    /// `path` when it is already an http(s) URL, otherwise `path` resolved against the source's base URL.
    public static func page(base: String, path: String?) -> URL? {
        let path = path?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let absolute = httpURL(path) { return absolute }
        guard var root = httpURL(base.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        if path.isEmpty { return root }
        // A scheme-relative URL would leave the source. Refuse it.
        if path.hasPrefix("//") { return nil }
        if !path.hasPrefix("/"), !root.absoluteString.hasSuffix("/") {
            root = URL(string: root.absoluteString + "/") ?? root
        }
        return URL(string: path, relativeTo: root)?.absoluteURL
    }

    private static func httpURL(_ string: String) -> URL? {
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else { return nil }
        return url
    }
}
