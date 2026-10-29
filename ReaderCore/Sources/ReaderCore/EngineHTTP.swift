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
}

/// One engine call's challenge, kept apart from every other call.
/// Two packages searching at once each hold one of these, so a `begin` on one cannot wipe the other.
public final class EngineCallTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var challenge: URL?

    public init() {}

    public func begin() {
        lock.lock()
        challenge = nil
        lock.unlock()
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

/// Whether a finished engine call should surface a bot check.
public enum EngineCallResult {
    /// A challenge counts only when the call failed. A source that recovered (a mirror that answered) stays a success.
    public static func botCheckURL(callFailed: Bool, challenge: URL?) -> URL? {
        callFailed ? challenge : nil
    }
}

/// The site a cookie belongs to: the registrable domain (example.com, bbc.co.uk), not every host visited.
public enum RegistrableDomain {
    /// Suffixes of more than one label. Anything else uses the last two labels.
    private static let multiPart: Set<String> = [
        "co.uk", "org.uk", "ac.uk", "gov.uk", "ltd.uk", "plc.uk", "me.uk", "net.uk",
        "co.jp", "ne.jp", "or.jp", "ac.jp",
        "com.au", "net.au", "org.au", "edu.au",
        "co.nz", "org.nz", "net.nz",
        "com.br", "com.mx", "com.ar", "com.tr", "com.hk", "com.sg",
        "co.kr", "co.in", "co.za", "co.id", "com.cn",
    ]

    public static func of(host: String) -> String {
        var host = host.lowercased()
        while host.hasPrefix(".") { host.removeFirst() }
        if host.isEmpty { return host }
        let labels = host.split(separator: ".").map(String.init)
        if labels.count <= 1 { return host }
        if labels.allSatisfy({ Int($0) != nil }) { return host }
        let lastTwo = labels.suffix(2).joined(separator: ".")
        if labels.count >= 3, multiPart.contains(lastTwo) {
            return labels.suffix(3).joined(separator: ".")
        }
        return lastTwo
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

    /// Every cookie the browser holds for `host`, clearance cookies included.
    public static func forHost(_ host: String, in cookies: [HTTPCookie]) -> [HTTPCookie] {
        cookies.filter { matches(domain: $0.domain, host: host) }
    }

    /// Cookies whose registrable domain is `host`'s. A login on another site is left out.
    public static func forRegistrableDomain(of host: String, in cookies: [HTTPCookie]) -> [HTTPCookie] {
        let want = RegistrableDomain.of(host: host)
        guard !want.isEmpty else { return [] }
        return cookies.filter { RegistrableDomain.of(host: $0.domain) == want }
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

    public init(cookies: [EngineCookieRecord], userAgents: [String: String]) {
        self.cookies = cookies
        self.userAgents = userAgents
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
            userAgents: userAgents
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
