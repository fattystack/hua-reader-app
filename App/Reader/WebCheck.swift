import SwiftUI
import WebKit

/// Cloudflare / bot checks for External Sources: the shared user agent, the retry policy and the check sheet.
enum WebCheck {
    struct Failure: Error {}

    /// One user agent for the check sheet and every engine request: Cloudflare ties a clearance to it.
    static let userAgent: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(v.majorVersion)_\(v.minorVersion) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(v.majorVersion).0 Mobile/15E148 Safari/604.1"
    }()

    /// Where a passed check leaves its cookies; only the engine's HTTP session reads it. A private in-memory jar, so
    /// package code never sees the app's own server cookies (`.shared`) and a clearance lasts until relaunch.
    static let cookies = URLSessionConfiguration.ephemeral.httpCookieStorage!

    /// Runs `request`; if it comes back as a challenge, shows the check via `present` and retries once.
    /// Throws `Failure` when it is still a challenge (the caller then shows `WebCheckNeeded`).
    static func run<R>(_ request: () async throws -> R, isChallenge: (R) -> Bool, present: () async -> Bool) async throws -> R {
        let first = try await request()
        guard isChallenge(first) else { return first }
        guard await present() else { throw Failure() }
        let second = try await request()
        if isChallenge(second) { throw Failure() }
        return second
    }

    /// Cookies the check sheet is done with: a `cf_clearance` for `host`'s domain.
    static func cleared(_ cookies: [HTTPCookie], host: String) -> [HTTPCookie]? {
        let domain = cookies.filter { matches($0, host: host) }
        return domain.contains { $0.name == "cf_clearance" } ? domain : nil
    }

    static func matches(_ cookie: HTTPCookie, host: String) -> Bool {
        let host = host.lowercased(), domain = cookie.domain.lowercased()
        // A leading dot means subdomains too; otherwise the cookie is host-only.
        guard domain.hasPrefix(".") else { return host == domain }
        let d = domain.dropFirst()
        return host == d || host.hasSuffix(domain)
    }
}

/// Shown when a source still fails after the check.
struct WebCheckNeeded: View {
    var open: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("This source needs a quick check", systemImage: "checkmark.shield")
        } description: {
            Text("Finish the check on the site, then try again.")
        } actions: {
            Button("Open in WebView", action: open).buttonStyle(.borderedProminent)
        }
    }
}

/// The check sheet: loads `url` (or `html` for fixtures) and closes itself once `cf_clearance` lands.
struct WebCheckView: View {
    let url: URL
    var html: String?
    var storage: HTTPCookieStorage = WebCheck.cookies
    var completion: (Bool) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var finished = false

    var body: some View {
        NavigationStack {
            WebCheckWeb(url: url, html: html) { cookies in
                guard !finished else { return }
                finished = true
                cookies.forEach(storage.setCookie)
                completion(true)
                dismiss()
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(url.host ?? "Check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        guard !finished else { return }
                        finished = true
                        completion(false)
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct WebCheckWeb: UIViewRepresentable {
    let url: URL
    let html: String?
    let onCleared: ([HTTPCookie]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(host: url.host ?? "", onCleared: onCleared) }

    func makeUIView(context: Context) -> WKWebView {
        // A fresh store each time: an old cf_clearance left over from another network would end the check before it runs.
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.customUserAgent = WebCheck.userAgent
        view.navigationDelegate = context.coordinator
        view.configuration.websiteDataStore.httpCookieStore.add(context.coordinator)
        if let html { view.loadHTMLString(html, baseURL: url) } else { view.load(URLRequest(url: url)) }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
    }

    final class Coordinator: NSObject, WKHTTPCookieStoreObserver, WKNavigationDelegate {
        let host: String
        let onCleared: ([HTTPCookie]) -> Void
        init(host: String, onCleared: @escaping ([HTTPCookie]) -> Void) { self.host = host; self.onCleared = onCleared }

        func cookiesDidChange(in store: WKHTTPCookieStore) { check(store) }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { check(webView.configuration.websiteDataStore.httpCookieStore) }

        private func check(_ store: WKHTTPCookieStore) {
            store.getAllCookies { [self] cookies in
                if let cleared = WebCheck.cleared(cookies, host: host) { onCleared(cleared) }
            }
        }
    }
}
