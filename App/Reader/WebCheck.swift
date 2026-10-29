import Foundation
import ReaderCore
import SwiftUI
import WebKit

/// Cloudflare / bot checks for External Sources: the shared user agent, the cookie jar and the in-app browser.
enum WebCheck {
    struct Failure: Error {}

    /// One user agent for the browser and every engine request that has not chosen its own.
    /// Cloudflare ties a clearance cookie to the agent that earned it.
    static let userAgent: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(v.majorVersion)_\(v.minorVersion) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(v.majorVersion).0 Mobile/15E148 Safari/604.1"
    }()

    /// Where a passed check leaves its cookies. A private jar, so a source never sees the app's own server cookies.
    /// Loaded from disk on launch and written back whenever the browser hands cookies over.
    static let cookies: HTTPCookieStorage = {
        let storage = URLSessionConfiguration.ephemeral.httpCookieStorage!
        load(into: storage)
        return storage
    }()

    private static let lock = NSLock()
    /// User agent the browser already used for a host. Engine requests for that host keep using it.
    private static var bound: [String: String] = [:]
    /// User agent a source put on a request before the browser was opened.
    private static var suggestedAgents: [String: String] = [:]

    /// The agent for an engine request to `host`. A bound browser agent wins, then the source's own header.
    static func userAgent(forHost host: String, suggested: String?) -> String {
        let host = host.lowercased()
        lock.lock()
        defer { lock.unlock() }
        if bound[host] == nil, let suggested, !suggested.isEmpty { suggestedAgents[host] = suggested }
        return EngineUserAgent.choose(bound: bound[host], suggested: suggested ?? suggestedAgents[host], fallback: userAgent)
    }

    /// The agent the browser will send, remembered so later engine requests for `host` match it.
    static func browserUserAgent(for host: String) -> String {
        let host = host.lowercased()
        lock.lock()
        let ua = EngineUserAgent.choose(bound: bound[host], suggested: suggestedAgents[host], fallback: userAgent)
        if !host.isEmpty { bound[host] = ua }
        lock.unlock()
        persist()
        return ua
    }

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
        let domain = EngineCookies.forHost(host, in: cookies)
        return domain.contains { $0.name == "cf_clearance" } ? domain : nil
    }

    static func matches(_ cookie: HTTPCookie, host: String) -> Bool {
        EngineCookies.matches(domain: cookie.domain, host: host)
    }

    /// Copies the browser's cookies for `hosts` into the engine jar and binds `userAgent` to those hosts.
    static func transfer(_ cookies: [HTTPCookie], hosts: [String], userAgent: String, into storage: HTTPCookieStorage) {
        let hosts = Array(Set(hosts.map { $0.lowercased() }.filter { !$0.isEmpty }))
        guard !hosts.isEmpty else { return }
        var seen = Set<String>()
        for host in hosts {
            for cookie in EngineCookies.forHost(host, in: cookies) {
                let key = "\(cookie.name)|\(cookie.domain)|\(cookie.path)"
                guard seen.insert(key).inserted else { continue }
                storage.setCookie(cookie)
            }
        }
        lock.lock()
        for host in hosts { bound[host] = userAgent }
        lock.unlock()
        persist()
    }

    /// Reads the shared web cookie store and transfers the cookies for `hosts`.
    static func pullCookies(hosts: [String], userAgent: String, into storage: HTTPCookieStorage = cookies, done: @escaping () -> Void = {}) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { found in
            transfer(found, hosts: hosts, userAgent: userAgent, into: storage)
            done()
        }
    }

    /// Forgets every cookie and bound user agent, including the ones the in-app browser kept.
    static func clearCookies() {
        cookies.cookies?.forEach(cookies.deleteCookie)
        lock.lock()
        bound.removeAll()
        suggestedAgents.removeAll()
        lock.unlock()
        if let url = archiveURL() { try? FileManager.default.removeItem(at: url) }
        WKWebsiteDataStore.default().removeData(ofTypes: [WKWebsiteDataTypeCookies], modifiedSince: .distantPast) {}
    }

    private static func archiveURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("ExternalSources", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("cookies.json")
    }

    private static func load(into storage: HTTPCookieStorage) {
        guard let url = archiveURL(), let data = try? Data(contentsOf: url),
              let archive = try? EngineCookieArchive.decode(data).valid() else { return }
        EngineCookies.install(archive.cookies, into: storage)
        lock.lock()
        bound = archive.userAgents
        lock.unlock()
    }

    private static func persist() {
        lock.lock()
        let agents = bound
        lock.unlock()
        let records = (cookies.cookies ?? []).compactMap(EngineCookieRecord.init)
        guard let url = archiveURL(), let data = try? EngineCookieArchive(cookies: records, userAgents: agents).valid().encode() else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// Shown when a source still needs a check the reader can open in the browser.
struct WebCheckNeeded: View {
    var retry: (() -> Void)?
    var open: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("This site wants to check you're human", systemImage: "checkmark.shield")
        } description: {
            Text("Open the site in the browser and finish the check.")
        } actions: {
            Button("Open in Browser", action: open).buttonStyle(.borderedProminent)
            if let retry { Button("Try Again", action: retry) }
        }
    }
}

/// A page the in-app browser should open, with the user agent the engine will keep using for that host.
struct BrowserRequest: Identifiable {
    let url: URL
    let userAgent: String
    var id: String { url.absoluteString }

    init(url: URL) {
        self.url = url
        userAgent = WebCheck.browserUserAgent(for: url.host ?? "")
    }
}

extension View {
    /// Presents the shared browser. `onClose` runs after that site's cookies have been copied into the engine jar.
    func inAppBrowser(_ page: Binding<BrowserRequest?>, onClose: @escaping () -> Void) -> some View {
        sheet(item: page) { request in
            WebCheckView(url: request.url, userAgent: request.userAgent, onClose: onClose)
        }
    }
}

/// The in-app browser: the same web view for a bot check, a login, or a look around the source.
/// The user passes any check by hand. Closing copies that site's cookies into the engine jar.
struct WebCheckView: View {
    let url: URL
    var html: String?
    var userAgent: String = WebCheck.userAgent
    var storage: HTTPCookieStorage = WebCheck.cookies
    var completion: (Bool) -> Void = { _ in }
    var onClose: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var pageTitle = ""
    @State private var current: URL?
    @State private var canBack = false
    @State private var canForward = false
    @State private var actions = WebPageActions()

    private var heading: String { pageTitle.isEmpty ? (url.host ?? "Browser") : pageTitle }

    var body: some View {
        NavigationStack {
            WebCheckWeb(
                url: url, html: html, userAgent: userAgent, actions: actions, storage: storage,
                onUpdate: { title, page, back, forward in
                    pageTitle = title
                    current = page
                    canBack = back
                    canForward = forward
                },
                onClose: finish
            )
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(heading)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(heading).font(.headline).lineLimit(1)
                        if let host = (current ?? url).host {
                            Text(host).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        openURL(current ?? url)
                    } label: {
                        Image(systemName: "safari")
                    }
                    .accessibilityLabel("Open in Safari")
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { actions.goBack() } label: { Image(systemName: "chevron.backward") }
                        .disabled(!canBack)
                        .accessibilityLabel("Back")
                    Button { actions.goForward() } label: { Image(systemName: "chevron.forward") }
                        .disabled(!canForward)
                        .accessibilityLabel("Forward")
                    Button { actions.reload() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Reload")
                    ShareLink(item: current ?? url) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share")
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func finish() {
        completion(true)
        onClose()
    }
}

final class WebPageActions {
    weak var webView: WKWebView?
    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() { webView?.reload() }
}

private struct WebCheckWeb: UIViewRepresentable {
    let url: URL
    let html: String?
    let userAgent: String
    let actions: WebPageActions
    let storage: HTTPCookieStorage
    let onUpdate: (String, URL?, Bool, Bool) -> Void
    let onClose: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(host: url.host ?? "", userAgent: userAgent, storage: storage, onUpdate: onUpdate, onClose: onClose)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // The default store is the one we copy from, and it keeps the check across launches.
        config.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: config)
        view.customUserAgent = userAgent
        view.navigationDelegate = context.coordinator
        view.configuration.websiteDataStore.httpCookieStore.add(context.coordinator)
        actions.webView = view
        if let html { view.loadHTMLString(html, baseURL: url) } else { view.load(URLRequest(url: url)) }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        actions.webView = view
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
        coordinator.finish()
    }

    final class Coordinator: NSObject, WKHTTPCookieStoreObserver, WKNavigationDelegate {
        let userAgent: String
        let storage: HTTPCookieStorage
        let onUpdate: (String, URL?, Bool, Bool) -> Void
        let onClose: () -> Void
        private var hosts: Set<String>
        private var finished = false

        init(host: String, userAgent: String, storage: HTTPCookieStorage, onUpdate: @escaping (String, URL?, Bool, Bool) -> Void, onClose: @escaping () -> Void) {
            self.userAgent = userAgent
            self.storage = storage
            self.onUpdate = onUpdate
            self.onClose = onClose
            hosts = host.isEmpty ? [] : [host.lowercased()]
        }

        func cookiesDidChange(in store: WKHTTPCookieStore) { sync(store) }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { note(webView) }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            note(webView)
            sync(webView.configuration.websiteDataStore.httpCookieStore)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // A link that asks for a new window stays in this sheet, so login and the check can be followed by hand.
            if navigationAction.targetFrame == nil, let next = navigationAction.request.url {
                webView.load(URLRequest(url: next))
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func finish() {
            guard !finished else { return }
            finished = true
            let hosts = Array(hosts)
            WebCheck.pullCookies(hosts: hosts, userAgent: userAgent, into: storage) { [onClose] in
                Task { @MainActor in onClose() }
            }
        }

        private func note(_ webView: WKWebView) {
            if let host = webView.url?.host { hosts.insert(host.lowercased()) }
            let title = webView.title ?? ""
            let page = webView.url
            let back = webView.canGoBack
            let forward = webView.canGoForward
            Task { @MainActor in onUpdate(title, page, back, forward) }
        }

        private func sync(_ store: WKHTTPCookieStore) {
            let hosts = Array(hosts)
            store.getAllCookies { [userAgent, storage] cookies in
                WebCheck.transfer(cookies, hosts: hosts, userAgent: userAgent, into: storage)
            }
        }
    }
}
