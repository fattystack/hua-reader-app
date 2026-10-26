import Foundation

/// Whether saved server credentials may be attached to a request. Only the saved server's own
/// origin (same scheme, host and port) qualifies, so feed-supplied links to other hosts, other
/// ports or a plain-http downgrade never receive the password.
public func shouldSendCredentials(server: URL, to request: URL) -> Bool {
    guard let a = origin(server), let b = origin(request) else { return false }
    return a == b
}

private func origin(_ url: URL) -> [String]? {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
          let host = url.host?.lowercased(), !host.isEmpty else { return nil }
    return [scheme, host, String(url.port ?? (scheme == "https" ? 443 : 80))]
}
