import Foundation
import Network
import ReaderCore
import WebKit

/// Runs installed novel plugins (LNReader format), each in its own hidden web view, created on first use.
///
/// A plugin's page loads `lnreader-runtime.js` (built from App/NovelPluginRuntime) and that plugin's script, nothing
/// else. Plugins never share a page, so one cannot read or replace another's globals, and Reader knows which plugin
/// sent a message by the page it came from. The page's content security policy blocks every network request it could
/// make itself, so a plugin reaches the internet only through the `lnreader` message handler, which answers with
/// URLSession: http and https only, never this device or the local network, with size and time limits, and with that
/// plugin's own cookie jar. The pages run in WebKit's own process, so a plugin cannot touch the app's memory or files.
@MainActor
final class NovelPluginRuntime: NSObject, WKNavigationDelegate {
    static let shared = NovelPluginRuntime()

    /// How long one plugin call may take, requests included.
    static let callTimeout: Duration = .seconds(60)
    /// Pages kept at once. Past this the least recently used idle one is closed; it reloads when next used.
    static let maxPages = 4

    private static let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8">\
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'">\
        </head><body></body></html>
        """

    private var pages: [String: PluginPage] = [:]
    /// Loads under way, so callers asking for the same plugin at once share one page.
    private var loading: [String: Task<NovelPluginDescriptor, Error>] = [:]
    private var useCount = 0
    private var runtimeScript: String?
    private let storage = NovelPluginStorage()

    // MARK: Calls

    /// The plugin's description, loading its installed script first if needed.
    func descriptor(_ pluginID: String) async throws -> NovelPluginDescriptor {
        if let page = pages[pluginID], let known = page.descriptor {
            touch(page)
            return known
        }
        if let pending = loading[pluginID] { return try await pending.value }
        guard NovelPluginRepo.isValidID(pluginID),
              let code = try? String(contentsOf: NovelPlugins.codeURL(pluginID), encoding: .utf8) else { throw NovelPluginError.notInstalled }
        return try await load(pluginID, code: code)
    }

    /// Loads `code` as `pluginID` in a fresh page and returns its description. Install uses this to reject a script
    /// that is not a plugin. An update gets a new page, so the new script never sees the old one's globals.
    @discardableResult
    func load(_ pluginID: String, code: String) async throws -> NovelPluginDescriptor {
        close(pluginID)
        let task = Task { @MainActor in try await self.start(pluginID, code: code) }
        loading[pluginID] = task
        defer { if loading[pluginID] == task { loading[pluginID] = nil } }
        return try await task.value
    }

    /// Closes the plugin's page and drops what Reader holds for it: its stored values (reread from disk next time)
    /// and its cookies. After uninstall, or before an update loads its new script.
    func forget(_ pluginID: String) {
        close(pluginID)
        storage.forget(pluginID)
        NovelPluginFetch.forget(pluginID)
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
        guard let page = pages[pluginID] else { throw Self.stopped }
        guard let argsData = try? JSONSerialization.data(withJSONObject: args),
              let argsJSON = String(data: argsData, encoding: .utf8) else { throw NovelPluginError.badReply }
        page.busy += 1
        defer { page.busy -= 1 }
        touch(page)
        let webView = page.webView
        let reply: String?
        do {
            reply = try await withTimeout {
                try await webView.callAsyncJavaScript(
                    "return await __lnr.call(id, method, JSON.parse(args))",
                    arguments: ["id": pluginID, "method": method, "args": argsJSON], in: nil, contentWorld: .page
                ) as? String
            }
        } catch NovelPluginError.timedOut {
            // The script may be stuck in a loop WebKit cannot interrupt. A fresh page answers the next call.
            if pages[pluginID] === page { close(pluginID) }
            throw NovelPluginError.timedOut
        }
        return try NovelPluginReply.decode(T.self, from: reply ?? "")
    }

    private static let stopped = NovelPluginError.source("The source stopped unexpectedly. Try again.")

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

    // MARK: Pages

    /// Opens a page for the plugin, waits for it, and loads the script into it.
    private func start(_ pluginID: String, code: String) async throws -> NovelPluginDescriptor {
        let page = try makePage(pluginID)
        pages[pluginID] = page
        page.busy += 1
        defer { page.busy -= 1 }
        do {
            if !page.ready { try await withCheckedThrowingContinuation { page.waiters.append($0) } }
            let stored = storage.json(pluginID)
            let webView = page.webView
            let reply = try await withTimeout {
                try await webView.callAsyncJavaScript(
                    "return __lnr.load(id, code, stored)",
                    arguments: ["id": pluginID, "code": code, "stored": stored], in: nil, contentWorld: .page
                ) as? String
            }
            let descriptor = try NovelPluginReply.decode(NovelPluginDescriptor.self, from: reply ?? "")
            guard pages[pluginID] === page else { throw Self.stopped }
            page.descriptor = descriptor
            Task.detached(priority: .utility) { NovelPlugins.saveDescriptor(descriptor, for: pluginID) }
            touch(page)
            closeIdlePages()
            return descriptor
        } catch {
            if pages[pluginID] === page { close(pluginID) }
            throw error
        }
    }

    private func makePage(_ pluginID: String) throws -> PluginPage {
        if runtimeScript == nil {
            runtimeScript = Bundle.main.url(forResource: "lnreader-runtime", withExtension: "js")
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
        guard let script = runtimeScript else { throw NovelPluginError.source("The novel plugin runtime is missing from this build.") }
        let configuration = WKWebViewConfiguration()
        // Nothing the page stores outlives the app session; plugin storage goes through the handler instead.
        configuration.websiteDataStore = .nonPersistent()
        let controller = configuration.userContentController
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        controller.addScriptMessageHandler(
            NovelPluginHandler(pluginID: pluginID, storage: storage), contentWorld: .page, name: "lnreader"
        )
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        webView.navigationDelegate = self
        webView.loadHTMLString(Self.page, baseURL: nil)
        return PluginPage(pluginID: pluginID, webView: webView)
    }

    private func touch(_ page: PluginPage) {
        useCount += 1
        page.lastUse = useCount
    }

    /// Past `maxPages`, closes the least recently used pages that have no call running.
    private func closeIdlePages() {
        while pages.count > Self.maxPages {
            guard let oldest = pages.values.filter({ $0.busy == 0 }).min(by: { $0.lastUse < $1.lastUse }) else { return }
            close(oldest.pluginID)
        }
    }

    /// Closes the page. Its stored values and cookies stay; it reloads on the next call.
    private func close(_ pluginID: String) {
        guard let page = pages.removeValue(forKey: pluginID) else { return }
        page.webView.navigationDelegate = nil
        page.webView.stopLoading()
        page.webView.configuration.userContentController.removeAllScriptMessageHandlers()
        page.finishWaiting(Self.stopped)
    }

    private func page(for webView: WKWebView) -> PluginPage? { pages.values.first { $0.webView === webView } }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let page = page(for: webView) else { return }
        page.ready = true
        page.finishWaiting(nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if let page = page(for: webView) { close(page.pluginID) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if let page = page(for: webView) { close(page.pluginID) }
    }

    /// The page may only ever show the runtime document.
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let scheme = navigationAction.request.url?.scheme?.lowercased()
        decisionHandler(scheme == nil || scheme == "about" ? .allow : .cancel)
    }

    /// WebKit's process for the page ended (memory pressure, a crash). The next call opens a new page.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if let page = page(for: webView) { close(page.pluginID) }
    }
}

/// One plugin's page.
@MainActor
private final class PluginPage {
    let pluginID: String
    let webView: WKWebView
    var ready = false
    var waiters: [CheckedContinuation<Void, Error>] = []
    var descriptor: NovelPluginDescriptor?
    /// Calls running in the page. A busy page is never closed to make room.
    var busy = 0
    var lastUse = 0

    init(pluginID: String, webView: WKWebView) {
        self.pluginID = pluginID
        self.webView = webView
    }

    func finishWaiting(_ error: Error?) {
        let waiting = waiters
        waiters = []
        for waiter in waiting {
            if let error { waiter.resume(throwing: error) } else { waiter.resume() }
        }
    }
}

/// Answers one plugin page's messages: `fetch` through URLSession, `storage` writes kept on disk. It belongs to that
/// page alone, so the plugin is known from where the message arrived, never from anything the page says.
@MainActor
private final class NovelPluginHandler: NSObject, WKScriptMessageHandlerWithReply {
    let pluginID: String
    let storage: NovelPluginStorage

    init(pluginID: String, storage: NovelPluginStorage) {
        self.pluginID = pluginID
        self.storage = storage
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any], let op = body["op"] as? String else {
            return (nil, "Bad message")
        }
        switch op {
        case "fetch":
            guard let request = NovelPluginFetch.Request(body) else { return (["error": "Mango Reader only loads http and https links."], nil) }
            guard !NovelPluginFetch.isLocal(request.url) else {
                return (["error": "Novel sources can’t reach this device or your local network."], nil)
            }
            let reply = await NovelPluginFetch.perform(request, pluginID: pluginID)
            return (reply.dictionary, nil)
        case "storage":
            guard let key = body["key"] as? String else { return (nil, nil) }
            storage.set(pluginID, key: key, item: body["value"] as? String)
            return (nil, nil)
        default:
            return (nil, "Unknown message")
        }
    }
}

/// Each plugin's stored values, kept in its folder as storage.json.
@MainActor
private final class NovelPluginStorage {
    /// Key to the item JSON the runtime wrote, per plugin.
    private var stores: [String: [String: String]] = [:]

    /// The plugin's stored values as one JSON object, for the runtime to load with the plugin.
    func json(_ pluginID: String) -> String {
        var object: [String: Any] = [:]
        for (key, item) in store(pluginID) {
            if let value = try? JSONSerialization.jsonObject(with: Data(item.utf8), options: .fragmentsAllowed) { object[key] = value }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    func forget(_ pluginID: String) { stores[pluginID] = nil }

    private func store(_ pluginID: String) -> [String: String] {
        if let cached = stores[pluginID] { return cached }
        let saved = (try? Data(contentsOf: NovelPlugins.storageURL(pluginID)))
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        stores[pluginID] = saved
        return saved
    }

    // shortcut: every write rewrites the plugin's small storage file; batch the writes if a plugin stores a lot.
    func set(_ pluginID: String, key: String, item: String?) {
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

    /// True for this device and the local network, where the user's own servers usually are: loopback, private,
    /// link-local and carrier-grade NAT (Tailscale) addresses, `.local` and single-label names. Plugins may not reach
    /// them, directly or through a redirect.
    nonisolated static func isLocal(_ url: URL) -> Bool {
        guard var host = url.host?.lowercased(), !host.isEmpty else { return true }
        host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        if !host.contains(".") && !host.contains(":") { return true }
        if host == "localhost" || [".localhost", ".local", ".home.arpa", ".internal", ".lan"].contains(where: { host.hasSuffix($0) }) {
            return true
        }
        if let v4 = IPv4Address(host) { return isLocal(v4) }
        if let v6 = IPv6Address(host) {
            let bytes = [UInt8](v6.rawValue)
            if v6.isLoopback || v6.isLinkLocal || bytes.allSatisfy({ $0 == 0 }) { return true }
            if bytes[0] & 0xFE == 0xFC { return true } // fc00::/7, unique local
            if let mapped = v6.asIPv4 { return isLocal(mapped) }
            return false
        }
        // A name never ends in a number, so this is an address in a form the resolver still reads (127.1, 0x7f.0.0.1).
        let last = host.split(separator: ".").last.map(String.init) ?? ""
        return last.allSatisfy(\.isNumber) || last.hasPrefix("0x")
    }

    private nonisolated static func isLocal(_ address: IPv4Address) -> Bool {
        let b = [UInt8](address.rawValue)
        return b[0] == 0 || b[0] == 10 || b[0] == 127 || (b[0] == 169 && b[1] == 254) || (b[0] == 172 && (16...31).contains(b[1]))
            || (b[0] == 192 && b[1] == 168) || (b[0] == 100 && (64...127).contains(b[1])) || b[0] >= 224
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
            let (bytes, response) = try await session(for: pluginID).bytes(for: urlRequest, delegate: LocalRedirectGuard())
            guard let http = response as? HTTPURLResponse else { return Reply(error: "The site sent no HTTP answer.") }
            let tooLarge = Reply(error: "The page is too large.")
            guard http.expectedContentLength <= Int64(maxBytes) else { return tooLarge }
            // Bytes go into an array (cheap per byte) and become Data once; Data.append per byte cost tens of
            // milliseconds on a large chapter page.
            var buffer: [UInt8] = []
            if http.expectedContentLength > 0 { buffer.reserveCapacity(Int(http.expectedContentLength)) }
            for try await byte in bytes {
                buffer.append(byte)
                if buffer.count > maxBytes { return tooLarge }
            }
            let data = Data(buffer)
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

/// Stops a plugin's request from being redirected to this device, the local network, or anything but http(s).
/// The plugin then gets the redirect answer itself.
final class LocalRedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let url = request.url, NovelPluginRepo.webURL(url.absoluteString) != nil, !NovelPluginFetch.isLocal(url) else { return nil }
        return request
    }
}
