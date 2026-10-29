import Foundation
import ReaderCore
import SwiftUI
import WebKit

/// Cloudflare / bot checks for External Sources: one cookie jar and user agent per package, and the in-app browser.
enum WebCheck {
    struct Failure: Error {}

    /// One user agent for the browser and every engine request that has not chosen its own.
    /// Cloudflare ties a clearance cookie to the agent that earned it.
    static let userAgent: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(v.majorVersion)_\(v.minorVersion) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(v.majorVersion).0 Mobile/15E148 Safari/604.1"
    }()

    private static let lock = NSLock()
    /// Private jars. Never `HTTPCookieStorage.shared`, so a source never sees the app's own server cookies, or another source's.
    private static var jars: [String: HTTPCookieStorage] = [:]
    private static var sessions: [String: URLSession] = [:]
    /// User agent the browser already used, per package and host. Engine requests for that host keep using it.
    private static var bound: [String: [String: String]] = [:]
    /// User agent a source put on a request before the browser was opened.
    private static var suggestedAgents: [String: [String: String]] = [:]

    /// This package's jar. A new private store, loaded from that package's file.
    static func jar(for packageID: String) -> HTTPCookieStorage {
        lock.lock()
        if let existing = jars[packageID] { lock.unlock(); return existing }
        lock.unlock()
        let storage = URLSessionConfiguration.ephemeral.httpCookieStorage!
        if let url = archiveURL(for: packageID), let data = try? Data(contentsOf: url),
           let archive = try? EngineCookieArchive.decode(data).valid() {
            EngineCookies.install(archive.cookies, into: storage)
            lock.lock()
            bound[packageID] = archive.userAgents
            lock.unlock()
        }
        lock.lock()
        if let existing = jars[packageID] { lock.unlock(); return existing }
        jars[packageID] = storage
        lock.unlock()
        return storage
    }

    /// The session whose cookie jar is `packageID`'s and nobody else's.
    static func session(for packageID: String) -> URLSession {
        lock.lock()
        if let existing = sessions[packageID] { lock.unlock(); return existing }
        lock.unlock()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.httpCookieStorage = jar(for: packageID)
        config.httpAdditionalHeaders = ["User-Agent": userAgent]
        let made = URLSession(configuration: config)
        lock.lock()
        if let existing = sessions[packageID] { lock.unlock(); return existing }
        sessions[packageID] = made
        lock.unlock()
        return made
    }

    /// The agent for an engine request to `host`. A bound browser agent wins, then the source's own header.
    static func userAgent(forPackage packageID: String, host: String, suggested: String?) -> String {
        let host = host.lowercased()
        let site = RegistrableDomain.of(host: host)
        lock.lock()
        defer { lock.unlock() }
        if bound[packageID]?[host] == nil, let suggested, !suggested.isEmpty {
            suggestedAgents[packageID, default: [:]][host] = suggested
        }
        let boundUA = bound[packageID]?[host] ?? bound[packageID]?[site]
        let remembered = suggestedAgents[packageID]?[host] ?? suggestedAgents[packageID]?[site]
        return EngineUserAgent.choose(bound: boundUA, suggested: suggested ?? remembered, fallback: userAgent)
    }

    /// The agent the browser will send, remembered so later engine requests for this package and host match it.
    static func browserUserAgent(forPackage packageID: String, host: String) -> String {
        let host = host.lowercased()
        let site = RegistrableDomain.of(host: host)
        lock.lock()
        let ua = EngineUserAgent.choose(
            bound: bound[packageID]?[host] ?? bound[packageID]?[site],
            suggested: suggestedAgents[packageID]?[host] ?? suggestedAgents[packageID]?[site],
            fallback: userAgent
        )
        if !host.isEmpty { bound[packageID, default: [:]][host] = ua }
        if !site.isEmpty { bound[packageID, default: [:]][site] = ua }
        lock.unlock()
        persist(packageID)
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

    /// Copies cookies for `scopeHost`'s registrable domain into this package's jar and binds `userAgent` there.
    /// A login on some other site (accounts.google.com, for one) is not copied.
    static func transfer(_ cookies: [HTTPCookie], scopeHost: String, userAgent: String, packageID: String, into storage: HTTPCookieStorage) {
        guard !scopeHost.isEmpty else { return }
        for cookie in EngineCookies.forRegistrableDomain(of: scopeHost, in: cookies) {
            storage.setCookie(cookie)
        }
        let host = scopeHost.lowercased()
        let site = RegistrableDomain.of(host: host)
        lock.lock()
        if !host.isEmpty { bound[packageID, default: [:]][host] = userAgent }
        if !site.isEmpty { bound[packageID, default: [:]][site] = userAgent }
        lock.unlock()
        persist(packageID)
    }

    /// Reads the web cookie store and transfers the opener's site into `storage`.
    static func pullCookies(scopeHost: String, userAgent: String, packageID: String, into storage: HTTPCookieStorage, done: @escaping () -> Void = {}) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { found in
            transfer(found, scopeHost: scopeHost, userAgent: userAgent, packageID: packageID, into: storage)
            done()
        }
    }

    /// Forgets every package's cookies and bound user agents, including the ones the in-app browser kept.
    static func clearCookies() {
        lock.lock()
        let storages = Array(jars.values)
        jars.removeAll()
        sessions.removeAll()
        bound.removeAll()
        suggestedAgents.removeAll()
        lock.unlock()
        for storage in storages { storage.cookies?.forEach(storage.deleteCookie) }
        if let dir = cookiesDirectory() { try? FileManager.default.removeItem(at: dir) }
        WKWebsiteDataStore.default().removeData(ofTypes: [WKWebsiteDataTypeCookies], modifiedSince: .distantPast) {}
    }

    private static func cookiesDirectory() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("ExternalSources/cookies", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // The old single file mixed every source's cookies. Drop it so it cannot be read back.
        try? FileManager.default.removeItem(at: base.appendingPathComponent("ExternalSources/cookies.json"))
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = dir
        try? folder.setResourceValues(values)
        return dir
    }

    private static func archiveURL(for packageID: String) -> URL? {
        guard let dir = cookiesDirectory() else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        let name = String(packageID.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return dir.appendingPathComponent((name.isEmpty ? "package" : name) + ".json")
    }

    private static func persist(_ packageID: String) {
        lock.lock()
        let agents = bound[packageID] ?? [:]
        let storage = jars[packageID]
        lock.unlock()
        let records = (storage?.cookies ?? []).compactMap(EngineCookieRecord.init)
        guard let url = archiveURL(for: packageID),
              let data = try? EngineCookieArchive(cookies: records, userAgents: agents).valid().encode() else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var file = url
        try? file.setResourceValues(values)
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
    let packageID: String
    var id: String { packageID + "|" + url.absoluteString }

    init(url: URL, packageID: String) {
        self.url = url
        self.packageID = packageID
        userAgent = WebCheck.browserUserAgent(forPackage: packageID, host: url.host ?? "")
    }
}

extension View {
    /// Presents the shared browser. `onClose` runs after that site's cookies have been copied into the engine jar.
    func inAppBrowser(_ page: Binding<BrowserRequest?>, onClose: @escaping () -> Void) -> some View {
        sheet(item: page) { request in
            WebCheckView(
                url: request.url, packageID: request.packageID, userAgent: request.userAgent,
                storage: WebCheck.jar(for: request.packageID), onClose: onClose
            )
        }
    }
}

/// The in-app browser: the same web view for a bot check, a login, or a look around the source.
/// The user passes any check by hand. Closing copies that site's cookies into the engine jar.
struct WebCheckView: View {
    let url: URL
    var packageID: String
    var html: String?
    var userAgent: String = WebCheck.userAgent
    var storage: HTTPCookieStorage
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
                url: url, html: html, userAgent: userAgent, packageID: packageID, actions: actions, storage: storage,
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
    let packageID: String
    let actions: WebPageActions
    let storage: HTTPCookieStorage
    let onUpdate: (String, URL?, Bool, Bool) -> Void
    let onClose: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(host: url.host ?? "", userAgent: userAgent, packageID: packageID, storage: storage, onUpdate: onUpdate, onClose: onClose)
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
        let packageID: String
        let storage: HTTPCookieStorage
        let onUpdate: (String, URL?, Bool, Bool) -> Void
        let onClose: () -> Void
        /// The site that opened the sheet. Logins on other hosts are not copied.
        private let scopeHost: String
        private var finished = false

        init(host: String, userAgent: String, packageID: String, storage: HTTPCookieStorage, onUpdate: @escaping (String, URL?, Bool, Bool) -> Void, onClose: @escaping () -> Void) {
            self.userAgent = userAgent
            self.packageID = packageID
            self.storage = storage
            self.onUpdate = onUpdate
            self.onClose = onClose
            scopeHost = host.lowercased()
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
            WebCheck.pullCookies(scopeHost: scopeHost, userAgent: userAgent, packageID: packageID, into: storage) { [onClose] in
                Task { @MainActor in onClose() }
            }
        }

        private func note(_ webView: WKWebView) {
            let title = webView.title ?? ""
            let page = webView.url
            let back = webView.canGoBack
            let forward = webView.canGoForward
            Task { @MainActor in onUpdate(title, page, back, forward) }
        }

        private func sync(_ store: WKHTTPCookieStore) {
            let scope = scopeHost
            store.getAllCookies { [userAgent, packageID, storage] cookies in
                WebCheck.transfer(cookies, scopeHost: scope, userAgent: userAgent, packageID: packageID, into: storage)
            }
        }
    }
}
