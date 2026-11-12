import CryptoKit
import Foundation
import ReaderCore
import SwiftUI
import WebKit

/// Cloudflare / bot checks for External Sources: one cookie jar and user agent per package, and the in-app browser.
enum WebCheck {
    /// One user agent for the browser and every engine request that has not chosen its own.
    /// Cloudflare ties a clearance cookie to the agent that earned it.
    static let userAgent: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(v.majorVersion)_\(v.minorVersion) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(v.majorVersion).0 Mobile/15E148 Safari/604.1"
    }()

    private static let lock = NSLock()
    /// Private jars. Never `HTTPCookieStorage.shared`, so a source never sees the app's own server cookies, or another source's.
    nonisolated(unsafe) private static var jars: [String: HTTPCookieStorage] = [:]
    nonisolated(unsafe) private static var sessions: [String: URLSession] = [:]
    /// User agent the browser already used, per package and host. Engine requests for that host keep using it.
    nonisolated(unsafe) private static var bound: [String: [String: String]] = [:]
    /// User agent a source put on a request before the browser was opened.
    nonisolated(unsafe) private static var suggestedAgents: [String: [String: String]] = [:]
    private static let suggestedLimit = 32
    private static let io = DispatchQueue(label: "reader.external-source-cookies", qos: .utility)
    /// Bumped by Clear cookies so a write already queued does not recreate the files.
    nonisolated(unsafe) private static var cookieGeneration = 0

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

    /// The session whose cookie jar is `packageID`'s and nobody else's. Its delegate refuses redirects to this device or
    /// the local network, so a site can't send a source's request there either; the source then gets the redirect itself.
    static func session(for packageID: String) -> URLSession {
        lock.lock()
        if let existing = sessions[packageID] { lock.unlock(); return existing }
        lock.unlock()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.httpCookieStorage = jar(for: packageID)
        config.httpAdditionalHeaders = ["User-Agent": userAgent]
        let made = URLSession(configuration: config, delegate: LocalRedirectGuard(), delegateQueue: nil)
        lock.lock()
        if let existing = sessions[packageID] { lock.unlock(); return existing }
        sessions[packageID] = made
        lock.unlock()
        return made
    }

    /// Stable id for this package's web store. The same package gets the same store after a relaunch.
    static func dataStoreIdentifier(for packageID: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("external-source:\(packageID)".utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    /// This package's web cookies. Not the shared default store.
    static func websiteDataStore(for packageID: String) -> WKWebsiteDataStore {
        WKWebsiteDataStore(forIdentifier: dataStoreIdentifier(for: packageID))
    }

    /// The agent for an engine request to `host`. A bound browser agent wins, then the source's own header.
    /// A bound host covers a request only when that host's cookie domain would: `foo.github.io` does not cover `bar.github.io`.
    static func userAgent(forPackage packageID: String, host: String, suggested: String?) -> String {
        let host = host.lowercased()
        lock.lock()
        defer { lock.unlock() }
        if storedAgent(bound[packageID], host: host) == nil, let suggested, !suggested.isEmpty {
            var map = suggestedAgents[packageID] ?? [:]
            map[host] = suggested
            if map.count > suggestedLimit {
                for key in map.keys where key != host && map.count > suggestedLimit { map.removeValue(forKey: key) }
            }
            suggestedAgents[packageID] = map
        }
        let boundUA = storedAgent(bound[packageID], host: host)
        let remembered = storedAgent(suggestedAgents[packageID], host: host)
        return EngineUserAgent.choose(bound: boundUA, suggested: suggested ?? remembered, fallback: userAgent)
    }

    /// The agent the browser will send, remembered so later engine requests for this package and host match it.
    /// Never the source's own agent: that is usually Chrome's, and Cloudflare's check doesn't pass in WebKit under it.
    static func browserUserAgent(forPackage packageID: String, host: String) -> String {
        let host = host.lowercased()
        lock.lock()
        let ua = EngineUserAgent.forBrowser(bound: storedAgent(bound[packageID], host: host), fallback: userAgent)
        if !host.isEmpty {
            bound[packageID, default: [:]][host] = ua
            suggestedAgents[packageID]?[host] = nil
            if suggestedAgents[packageID]?.isEmpty == true { suggestedAgents[packageID] = nil }
        }
        lock.unlock()
        persist(packageID)
        return ua
    }

    /// A stored host applies to `host` when it is that host, or its cookie domain (a leading dot) covers it.
    private static func storedAgent(_ map: [String: String]?, host: String) -> String? {
        guard let map else { return nil }
        if let exact = map[host] { return exact }
        for (key, value) in map {
            let domain = key.hasPrefix(".") ? key : "." + key
            if EngineCookies.matches(domain: domain, host: host) { return value }
        }
        return nil
    }

    /// Copies cookies whose domain matches `scopeHost` into this package's jar and binds `userAgent` to that host.
    /// A login on some other site (accounts.google.com, or another `*.github.io` site) is not copied.
    static func transfer(_ cookies: [HTTPCookie], scopeHost: String, userAgent: String, packageID: String, into storage: HTTPCookieStorage) {
        guard !scopeHost.isEmpty else { return }
        for cookie in EngineCookies.forHost(scopeHost, in: cookies) {
            storage.setCookie(cookie)
        }
        let host = scopeHost.lowercased()
        lock.lock()
        if !host.isEmpty {
            bound[packageID, default: [:]][host] = userAgent
            suggestedAgents[packageID]?[host] = nil
        }
        lock.unlock()
        persist(packageID)
    }

    /// Reads this package's web store and transfers the opener's host into `storage`.
    static func pullCookies(scopeHost: String, userAgent: String, packageID: String, into storage: HTTPCookieStorage, done: @escaping @MainActor () -> Void = {}) {
        let read = {
            websiteDataStore(for: packageID).httpCookieStore.getAllCookies { found in
                transfer(found, scopeHost: scopeHost, userAgent: userAgent, packageID: packageID, into: storage)
                done()
            }
        }
        if Thread.isMainThread { read() } else { DispatchQueue.main.async(execute: read) }
    }

    /// Forgets every package's cookies and bound user agents, including the ones the in-app browser kept.
    static func clearCookies() {
        let ids = knownPackageIDs()
        lock.lock()
        cookieGeneration += 1
        let storages = Array(jars.values)
        jars.removeAll()
        sessions.removeAll()
        bound.removeAll()
        suggestedAgents.removeAll()
        lock.unlock()
        for storage in storages { storage.cookies?.forEach(storage.deleteCookie) }
        io.async {
            if let dir = cookiesDirectory() { try? FileManager.default.removeItem(at: dir) }
        }
        let wipe = {
            for id in ids {
                websiteDataStore(for: id).removeData(ofTypes: [WKWebsiteDataTypeCookies], modifiedSince: .distantPast) {}
            }
            // Older builds wrote every source into the shared store.
            WKWebsiteDataStore.default().removeData(ofTypes: [WKWebsiteDataTypeCookies], modifiedSince: .distantPast) {}
        }
        if Thread.isMainThread { wipe() } else { DispatchQueue.main.async(execute: wipe) }
    }

    private static func knownPackageIDs() -> [String] {
        lock.lock()
        var ids = Set(jars.keys)
        lock.unlock()
        guard let dir = cookiesDirectory(),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return Array(ids) }
        for file in files where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file), let archive = try? EngineCookieArchive.decode(data),
               let id = archive.packageID, !id.isEmpty {
                ids.insert(id)
            } else {
                ids.insert(file.deletingPathExtension().lastPathComponent)
            }
        }
        return Array(ids)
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
        let generation = cookieGeneration
        let agents = bound[packageID] ?? [:]
        let records = (jars[packageID]?.cookies ?? []).compactMap(EngineCookieRecord.init)
        lock.unlock()
        let archive = EngineCookieArchive(cookies: records, userAgents: agents, packageID: packageID).valid()
        io.async {
            lock.lock()
            let current = cookieGeneration
            lock.unlock()
            guard generation == current, let url = archiveURL(for: packageID), let data = try? archive.encode() else { return }
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var file = url
            try? file.setResourceValues(values)
        }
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
            Button("Open in browser", action: open).accentButton()
            if let retry { Button("Try again", action: retry) }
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
                            Text(host).font(.caption2).foregroundStyle(Theme.secondary).lineLimit(1)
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
        // One store per package, so a login in this sheet is not visible to another source.
        let dataStore = WebCheck.websiteDataStore(for: packageID)
        config.websiteDataStore = dataStore
        let view = WKWebView(frame: .zero, configuration: config)
        view.customUserAgent = userAgent
        view.navigationDelegate = context.coordinator
        dataStore.httpCookieStore.add(context.coordinator)
        actions.webView = view
        let pending = storage.cookies ?? []
        let load = {
            if let html { _ = view.loadHTMLString(html, baseURL: url) } else { _ = view.load(URLRequest(url: url)) }
        }
        guard !pending.isEmpty else { load(); return view }
        let group = DispatchGroup()
        for cookie in pending {
            group.enter()
            dataStore.httpCookieStore.setCookie(cookie) { group.leave() }
        }
        group.notify(queue: .main, execute: load)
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
            WebCheck.pullCookies(scopeHost: scopeHost, userAgent: userAgent, packageID: packageID, into: storage) { [onClose] in onClose() }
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
