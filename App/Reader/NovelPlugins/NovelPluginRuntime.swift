import Foundation
import ReaderCore
import WebKit

/// Runs installed novel plugins (LNReader format) in one hidden web view, created on first use.
///
/// The page loads `lnreader-runtime.js` (built from App/NovelPluginRuntime) and nothing else. Its content security
/// policy blocks every network request the page could make itself, so a plugin reaches the internet only through
/// the `lnreader` message handler, which answers with URLSession: http and https only, with size and time limits.
/// The web view runs in WebKit's own process, so a misbehaving plugin cannot touch the app's memory or files.
@MainActor
final class NovelPluginRuntime: NSObject, WKNavigationDelegate {
    static let shared = NovelPluginRuntime()

    /// How long one plugin call may take, requests included.
    static let callTimeout: Duration = .seconds(60)

    private static let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8">\
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'">\
        </head><body></body></html>
        """

    private var webView: WKWebView?
    private var pageReady = false
    private var pageWaiters: [CheckedContinuation<Void, Error>] = []
    private var loaded: [String: NovelPluginDescriptor] = [:]
    private let bridge = NovelPluginBridge()

    // MARK: Calls

    /// The plugin's description, loading its installed script first if needed.
    func descriptor(_ pluginID: String) async throws -> NovelPluginDescriptor {
        if let known = loaded[pluginID] { return known }
        guard NovelPluginRepo.isValidID(pluginID),
              let code = try? String(contentsOf: NovelPlugins.codeURL(pluginID), encoding: .utf8) else { throw NovelPluginError.notInstalled }
        return try await load(pluginID, code: code)
    }

    /// Loads `code` as `pluginID` and returns its description. Install uses this to reject a script that is not a plugin.
    @discardableResult
    func load(_ pluginID: String, code: String) async throws -> NovelPluginDescriptor {
        let webView = try await readyPage()
        let stored = bridge.storageJSON(pluginID)
        let token = bridge.token(for: pluginID)
        let reply = try await withTimeout {
            try await webView.callAsyncJavaScript(
                "return __lnr.load(id, code, stored, token)",
                arguments: ["id": pluginID, "code": code, "stored": stored, "token": token], in: nil, contentWorld: .page
            ) as? String
        }
        let descriptor = try NovelPluginReply.decode(NovelPluginDescriptor.self, from: reply ?? "")
        loaded[pluginID] = descriptor
        return descriptor
    }

    /// Drops a plugin from the page, after uninstall or before an update loads its new script.
    func forget(_ pluginID: String) {
        loaded[pluginID] = nil
        bridge.forget(pluginID)
        webView?.evaluateJavaScript("window.__lnr && __lnr.forget(\(NovelPageController.quoted(pluginID)))") { _, _ in }
    }

    func popular(_ pluginID: String, page: Int, latest: Bool) async throws -> [NovelPluginNovel] {
        try await call(pluginID, "popular", ["page": page, "latest": latest])
    }

    func search(_ pluginID: String, term: String, page: Int) async throws -> [NovelPluginNovel] {
        try await call(pluginID, "search", ["term": term, "page": page])
    }

    func novel(_ pluginID: String, path: String) async throws -> NovelPluginDetail {
        try await call(pluginID, "novel", ["path": path])
    }

    func chapterPage(_ pluginID: String, path: String, page: Int) async throws -> NovelPluginPage {
        try await call(pluginID, "page", ["path": path, "page": page])
    }

    func chapter(_ pluginID: String, path: String) async throws -> String {
        try await call(pluginID, "chapter", ["path": path])
    }

    /// The page on the source's site, for opening in a browser.
    func webURL(_ pluginID: String, path: String, isNovel: Bool) async -> URL? {
        guard let link: String = try? await call(pluginID, "resolve", ["path": path, "isNovel": isNovel]) else { return nil }
        return NovelPluginRepo.webURL(link)
    }

    private func call<T: Decodable>(_ pluginID: String, _ method: String, _ args: [String: Any]) async throws -> T {
        _ = try await descriptor(pluginID)
        let webView = try await readyPage()
        guard let argsData = try? JSONSerialization.data(withJSONObject: args),
              let argsJSON = String(data: argsData, encoding: .utf8) else { throw NovelPluginError.badReply }
        let reply = try await withTimeout {
            try await webView.callAsyncJavaScript(
                "return await __lnr.call(id, method, JSON.parse(args))",
                arguments: ["id": pluginID, "method": method, "args": argsJSON], in: nil, contentWorld: .page
            ) as? String
        }
        return try NovelPluginReply.decode(T.self, from: reply ?? "")
    }

    /// Runs `work`, giving up after `callTimeout`. WebKit cannot cancel a running script, so a late answer is dropped.
    private func withTimeout(_ work: @escaping @MainActor @Sendable () async throws -> String?) async throws -> String? {
        let gate = Gate()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String?, Error>) in
            let timer = Task { @MainActor in
                try? await Task.sleep(for: Self.callTimeout)
                guard !Task.isCancelled else { return }
                if gate.claim() { continuation.resume(throwing: NovelPluginError.timedOut) }
            }
            Task { @MainActor in
                do {
                    let value = try await work()
                    timer.cancel()
                    if gate.claim() { continuation.resume(returning: value) }
                } catch {
                    timer.cancel()
                    if gate.claim() { continuation.resume(throwing: error) }
                }
            }
        }
    }

    @MainActor private final class Gate {
        private var done = false
        func claim() -> Bool {
            guard !done else { return false }
            done = true
            return true
        }
    }

    // MARK: Page

    private func readyPage() async throws -> WKWebView {
        if let webView, pageReady { return webView }
        if webView == nil, !makePage() {
            throw NovelPluginError.source("The novel plugin runtime is missing from this build.")
        }
        try await withCheckedThrowingContinuation { pageWaiters.append($0) }
        guard let webView else { throw NovelPluginError.badReply }
        return webView
    }

    /// False when the runtime script is missing from the app bundle.
    private func makePage() -> Bool {
        guard let url = Bundle.main.url(forResource: "lnreader-runtime", withExtension: "js"),
              let script = try? String(contentsOf: url, encoding: .utf8) else { return false }
        let configuration = WKWebViewConfiguration()
        // Nothing the page stores outlives the app session; plugin storage goes through the bridge instead.
        configuration.websiteDataStore = .nonPersistent()
        let controller = configuration.userContentController
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        controller.addScriptMessageHandler(bridge, contentWorld: .page, name: "lnreader")
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        webView.navigationDelegate = self
        self.webView = webView
        pageReady = false
        webView.loadHTMLString(Self.page, baseURL: nil)
        return true
    }

    private func finishWaiting(_ error: Error?) {
        let waiters = pageWaiters
        pageWaiters = []
        for waiter in waiters {
            if let error { waiter.resume(throwing: error) } else { waiter.resume() }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        pageReady = true
        finishWaiting(nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView else { return }
        reset()
        finishWaiting(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView else { return }
        reset()
        finishWaiting(error)
    }

    /// The page may only ever show the runtime document.
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let scheme = navigationAction.request.url?.scheme?.lowercased()
        decisionHandler(scheme == nil || scheme == "about" ? .allow : .cancel)
    }

    /// WebKit's process for the page ended (memory pressure, a crash). Start over on the next call.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        reset()
        finishWaiting(NovelPluginError.source("The source stopped unexpectedly. Try again."))
    }

    private func reset() {
        webView?.navigationDelegate = nil
        webView?.configuration.userContentController.removeAllScriptMessageHandlers()
        webView = nil
        pageReady = false
        loaded = [:]
    }
}

/// Answers the runtime's messages: `fetch` through URLSession, and `storage` writes kept per plugin on disk.
/// Every message carries the token Reader gave the plugin when it loaded. The plugin is found from that token, never
/// from anything else the page says, so one plugin cannot fetch with another's cookies or write another's storage.
@MainActor
private final class NovelPluginBridge: NSObject, WKScriptMessageHandlerWithReply {
    /// Each plugin's stored values: key to the item JSON the runtime wrote.
    private var stores: [String: [String: String]] = [:]
    /// Token to plugin id, and the reverse. A token is random and lives only for this app session.
    private var plugins: [String: String] = [:]
    private var tokens: [String: String] = [:]

    func token(for pluginID: String) -> String {
        if let token = tokens[pluginID] { return token }
        let token = UUID().uuidString + UUID().uuidString
        tokens[pluginID] = token
        plugins[token] = pluginID
        return token
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any], let op = body["op"] as? String,
              let token = body["token"] as? String, let plugin = plugins[token] else {
            return (nil, "Bad message")
        }
        switch op {
        case "fetch":
            guard let request = NovelPluginFetch.Request(body) else { return (["error": "Reader only loads http and https links."], nil) }
            let reply = await NovelPluginFetch.perform(request, pluginID: plugin)
            return (reply.dictionary, nil)
        case "storage":
            guard let key = body["key"] as? String else { return (nil, nil) }
            setStored(plugin, key: key, item: body["value"] as? String)
            return (nil, nil)
        default:
            return (nil, "Unknown message")
        }
    }

    /// The plugin's stored values as one JSON object, for the runtime to load with the plugin.
    func storageJSON(_ pluginID: String) -> String {
        var object: [String: Any] = [:]
        for (key, item) in store(pluginID) {
            if let value = try? JSONSerialization.jsonObject(with: Data(item.utf8), options: .fragmentsAllowed) { object[key] = value }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// After uninstall or before an update: its stored values are reread, its token and its cookies dropped.
    func forget(_ pluginID: String) {
        stores[pluginID] = nil
        if let token = tokens.removeValue(forKey: pluginID) { plugins[token] = nil }
        NovelPluginFetch.forget(pluginID)
    }

    private func store(_ pluginID: String) -> [String: String] {
        if let cached = stores[pluginID] { return cached }
        let saved = (try? Data(contentsOf: NovelPlugins.storageURL(pluginID)))
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        stores[pluginID] = saved
        return saved
    }

    // shortcut: every write rewrites the plugin's small storage file; batch the writes if a plugin stores a lot.
    private func setStored(_ pluginID: String, key: String, item: String?) {
        var values = store(pluginID)
        guard key.count <= 512, (item?.count ?? 0) <= 256 * 1024 else { return }
        values[key] = item
        if values.count > 2000 { return }
        stores[pluginID] = values
        let url = NovelPlugins.storageURL(pluginID)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(values).write(to: url, options: .atomic)
    }
}

/// The network side of the runtime's `fetch`.
enum NovelPluginFetch {
    static let maxBytes = 20 * 1024 * 1024
    static let timeout: TimeInterval = 30

    /// Headers URLSession sets itself; passing them on would confuse it.
    private static let managedHeaders: Set<String> = ["accept-encoding", "connection", "content-length", "host", "transfer-encoding", "keep-alive"]

    /// Headers the plugin never sees. Its cookies stay in its own jar, which sends them back by itself.
    private static let hiddenHeaders: Set<String> = ["content-encoding", "content-length", "set-cookie", "set-cookie2"]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var sessions: [String: URLSession] = [:]

    /// The plugin's own session. Its cookie jar is private to the plugin (never `HTTPCookieStorage.shared`, which the
    /// user's Komga, Kavita and OPDS servers use), so a plugin sees neither the app's server cookies nor another
    /// plugin's. More > Clear cookies empties it with the extensions' jars.
    static func session(for pluginID: String) -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        if let existing = sessions[pluginID] { return existing }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.httpCookieStorage = WebCheck.jar(for: NovelPlugins.package(pluginID))
        configuration.httpShouldSetCookies = true
        configuration.httpCookieAcceptPolicy = .always
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration)
        sessions[pluginID] = session
        return session
    }

    static func forget(_ pluginID: String) {
        lock.lock()
        let session = sessions.removeValue(forKey: pluginID)
        lock.unlock()
        session?.configuration.httpCookieStorage?.cookies?.forEach { session?.configuration.httpCookieStorage?.deleteCookie($0) }
        session?.finishTasksAndInvalidate()
    }

    struct Request: Sendable {
        var url: URL
        var method: String
        var headers: [String: String]
        var body: Data?

        init?(_ message: [String: Any]) {
            guard let text = message["url"] as? String, let url = NovelPluginRepo.webURL(text) else { return nil }
            self.url = url
            let method = ((message["method"] as? String) ?? "GET").uppercased()
            guard ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"].contains(method) else { return nil }
            self.method = method
            var headers: [String: String] = [:]
            for (key, value) in (message["headers"] as? [String: Any]) ?? [:] {
                guard !NovelPluginFetch.managedHeaders.contains(key.lowercased()) else { continue }
                headers[key] = "\(value)"
            }
            self.headers = headers
            body = (message["body"] as? String).flatMap { Data(base64Encoded: $0) }
        }
    }

    struct Reply: Sendable {
        var error: String?
        var status = 0
        var statusText = ""
        var url = ""
        var headers: [[String]] = []
        var body = ""

        var dictionary: [String: Any] {
            if let error { return ["error": error] }
            return ["status": status, "statusText": statusText, "url": url, "headers": headers, "body": body]
        }
    }

    static func perform(_ request: Request, pluginID: String) async -> Reply {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        for (key, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: key) }
        if request.method != "GET", request.method != "HEAD" { urlRequest.httpBody = request.body }
        do {
            // Streamed, so a huge answer is dropped at the limit instead of being held in memory first.
            let (bytes, response) = try await session(for: pluginID).bytes(for: urlRequest)
            guard let http = response as? HTTPURLResponse else { return Reply(error: "The site sent no HTTP answer.") }
            let tooLarge = Reply(error: "The page is too large.")
            guard http.expectedContentLength <= Int64(maxBytes) else { return tooLarge }
            var data = Data()
            if http.expectedContentLength > 0 { data.reserveCapacity(Int(http.expectedContentLength)) }
            for try await byte in bytes {
                data.append(byte)
                if data.count > maxBytes { return tooLarge }
            }
            let headers = http.allHeaderFields.compactMap { key, value -> [String]? in
                guard let name = key as? String, !hiddenHeaders.contains(name.lowercased()) else { return nil }
                return [name, "\(value)"]
            }
            return Reply(
                status: http.statusCode, statusText: HTTPURLResponse.localizedString(forStatusCode: http.statusCode),
                url: http.url?.absoluteString ?? request.url.absoluteString, headers: headers, body: data.base64EncodedString()
            )
        } catch {
            return Reply(error: error.localizedDescription)
        }
    }
}
