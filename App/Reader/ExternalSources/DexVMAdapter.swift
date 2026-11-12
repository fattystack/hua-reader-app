import DexVM
import Foundation
import ReaderCore
import os

/// Where a call waits for the engine's one thread.
private enum Lane {
    /// What the reader is waiting on: a series page, a search, a chapter's pages.
    case interactive
    /// Images (covers, pages), newest first.
    case images
    /// The Library refresh asking every Library series, oldest first, only when nothing else waits.
    case refresh
}

/// A refresh call that someone on screen may start waiting on, so it can move up to the interactive lane.
/// Touched only under the worker's lock.
private final class JobTicket: @unchecked Sendable {
    var promoted = false
}

/// The job queue the dexvm thread owns, so the thread never touches a freed engine.
private final class Worker: @unchecked Sendable {
    private let lock = NSCondition()
    private var jobs: [() -> Void] = []
    private var background: [() -> Void] = []
    private var refresh: [(ticket: JobTicket?, job: () -> Void)] = []

    /// Images run only when no interactive call waits; the Library refresh only when nothing else does. A Library
    /// with dozens of series from one site used to queue its refresh in front of the page the reader just opened.
    func add(_ lane: Lane = .interactive, ticket: JobTicket? = nil, _ job: @escaping () -> Void) {
        lock.lock()
        switch lane {
        case .interactive: jobs.append(job)
        case .images: background.append(job)
        case .refresh:
            if ticket?.promoted == true { jobs.append(job) } else { refresh.append((ticket, job)) }
        }
        lock.signal()
        lock.unlock()
    }

    /// The reader now waits on this refresh call (the series page opened while the Library refresh asks for it).
    func promote(_ ticket: JobTicket) {
        lock.lock()
        ticket.promoted = true
        if let i = refresh.firstIndex(where: { $0.ticket === ticket }) {
            jobs.append(refresh.remove(at: i).job)
            lock.signal()
        }
        lock.unlock()
    }

    func loop() {
        while true {
            lock.lock()
            while jobs.isEmpty && background.isEmpty && refresh.isEmpty { lock.wait() }
            let j: () -> Void
            if !jobs.isEmpty { j = jobs.removeFirst() }
            // Newest background job first: the covers just scrolled into view, not ones requested a screen ago.
            else if !background.isEmpty { j = background.removeLast() }
            else { j = refresh.removeFirst().job }
            lock.unlock()
            j()
        }
    }
}

/// One adapter = one APK. dexvm is not thread-safe and recurses deeply, so every call runs on one dedicated
/// big-stack thread; the APK is opened on that thread by the first call.
final class DexVMAdapter: ExternalSourceAdapter, @unchecked Sendable {
    private let apkPath: String
    /// This package's challenge trace and cookie jar. The HTTP callback receives it, not a process-wide trace.
    private let bridge: EngineBridge
    private let worker = Worker()
    private var engine: OpaquePointer? // worker thread only
    private let inflight = OSAllocatedUnfairLock(initialState: [String: Inflight]())

    /// A series' update call under way, and its place in the worker's queue.
    private struct Inflight: Sendable {
        let task: Task<ExternalUpdate, Error>
        let ticket: JobTicket
    }

    init(apkPath: String, packageID: String? = nil) {
        self.apkPath = apkPath
        let id = packageID ?? URL(fileURLWithPath: apkPath).deletingPathExtension().lastPathComponent
        bridge = EngineBridge(packageID: id)
        let worker = worker
        let t = Thread { worker.loop() }
        // shortcut: 64 MB stack guessed for the interpreter's recursion depth, measure before shipping.
        t.stackSize = 64 << 20
        t.name = "dexvm"
        t.start()
    }

    deinit {
        let e = engine
        worker.add { if let e { dex_close(e) }; Thread.exit() }
    }

    /// Worker thread only.
    private func opened() -> Result<OpaquePointer, ExternalSourceError> {
        if let engine { return .success(engine) }
        var err: UnsafeMutablePointer<CChar>?
        guard let e = dex_open(apkPath, &err) else {
            let msg = err.map { String(cString: $0) } ?? "unknown"
            err.map { dex_free_string($0) }
            return .failure(.failed("couldn't open it (\(msg))"))
        }
        dex_set_http(e, httpCallback, Unmanaged.passUnretained(bridge).toOpaque())
        // A fresh engine knows no sources yet; the indexes the app holds stay valid because this answers the same way each time.
        dex_sources_json(e).map { dex_free_string($0) }
        engine = e
        return .success(e)
    }

    /// Worker thread only. Drops the engine so the next call reopens the APK with fresh source instances.
    private func reset() {
        if let engine { dex_close(engine) }
        engine = nil
    }

    /// Worker thread only.
    private func ask(_ f: (OpaquePointer) -> UnsafeMutablePointer<CChar>?) -> Result<String, ExternalSourceError> {
        switch opened() {
        case .failure(let error): return .failure(error)
        case .success(let e):
            guard let p = f(e) else { return .failure(.failed("no answer")) }
            defer { dex_free_string(p) }
            return .success(String(cString: p))
        }
    }

    /// True when the engine's answer is a failure. A payload with no `error` field is a success, even if a mirror was challenged on the way.
    private static func callFailed(_ answer: Result<String, ExternalSourceError>) -> Bool {
        switch answer {
        case .failure: return true
        case .success(let raw):
            guard let data = raw.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) else { return true }
            return (obj as? [String: Any])?["error"] is String
        }
    }

    /// The engine's error text from a failed answer, for the Details button.
    private static func errorText(_ answer: Result<String, ExternalSourceError>) -> String? {
        switch answer {
        case .failure(let error): return error.detail ?? error.message
        case .success(let raw):
            let obj = raw.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            return obj?["error"] as? String
        }
    }

    private func call<T: Decodable>(
        background: Bool = false, ticket: JobTicket? = nil, _ f: @escaping (OpaquePointer) -> UnsafeMutablePointer<CChar>?
    ) async throws -> T {
        let job = Once<String>()
        let timedOut = OSAllocatedUnfairLock(initialState: false)
        let lane: Lane = background ? .images : (ExternalSources.isLibraryRefresh ? .refresh : .interactive)
        let raw = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                job.wait(cont)
                worker.add(lane, ticket: ticket) {
                    // Skipped if the caller already left (a cover scrolled away); the time limit starts only now.
                    guard !job.isFinished else { return }
                    // This call's trace only. Another package's worker has its own.
                    self.bridge.trace.begin()
                    Task {
                        try? await Task.sleep(for: .seconds(ExternalSources.callTimeout))
                        if !job.isFinished { timedOut.withLock { $0 = true } }
                        job.finish(.failure(ExternalSourceError.timeout))
                    }
                    var answer = self.ask(f)
                    // A source's own in-flight guard stays set if an earlier call never finished it; only a fresh instance clears it.
                    if case .success(let s) = answer, s.contains("must not be called concurrently") { self.reset(); answer = self.ask(f) }
                    // Read the trace here, before the caller resumes. A recovered success is left alone.
                    let challenge = self.bridge.trace.take()
                    let offline = self.bridge.trace.takeOffline()
                    if let blocked = EngineCallResult.botCheckURL(callFailed: Self.callFailed(answer), challenge: challenge) {
                        answer = .failure(.botCheck(url: blocked, packageID: self.bridge.packageID))
                    } else if offline, Self.callFailed(answer) {
                        // Only the bridge saw the URLError, so only it can tell "no connection" from "site down".
                        answer = .failure(.offline(detail: Self.errorText(answer)))
                    }
                    // The time limit fired while the source was still running: the call has now finished, so start clean.
                    // A caller that only left (backed out of a screen) is not a reason: reopening the APK made the
                    // next screen wait for it.
                    let abandoned = timedOut.withLock { $0 }
                    job.finish(answer.mapError { $0 as Error })
                    if abandoned && !background { self.reset() }
                }
            }
        } onCancel: {
            job.finish(.failure(CancellationError()))
        }
        let data = Data(raw.utf8)
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let e = obj["error"] as? String {
            throw ExternalSourceError.failed(e)
        }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw ExternalSourceError.failed("unreadable answer") }
    }

    private func json<T: Encodable>(_ v: T) -> String { (try? JSONEncoder().encode(v)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}" }

    func sources() async throws -> [ExternalSourceInfo] {
        struct Raw: Decodable { let index: Int; let name: String; let lang: String; let base_url: String?; let supports_latest: Bool? }
        let raw: [Raw] = try await call { dex_sources_json($0) }
        return raw.map {
            ExternalSourceInfo(index: $0.index, name: $0.name, lang: $0.lang, baseURL: $0.base_url ?? "", supportsLatest: $0.supports_latest ?? true)
        }
    }
    func popular(source: Int, page: Int) async throws -> ExternalSeriesPage {
        try await call { dex_popular_json($0, Int32(source), Int32(page)) }
    }
    func latest(source: Int, page: Int) async throws -> ExternalSeriesPage {
        try await call { dex_latest_json($0, Int32(source), Int32(page)) }
    }
    func search(source: Int, page: Int, query: String) async throws -> ExternalSeriesPage {
        try await search(source: source, page: page, query: query, filters: nil)
    }
    /// The engine builds a fresh filter list from the source and puts these states on it; nil keeps its defaults.
    func search(source: Int, page: Int, query: String, filters: [SourceFilter]?) async throws -> ExternalSeriesPage {
        guard let filters else { return try await call { dex_search_json($0, Int32(source), Int32(page), query, nil) } }
        let states = json(filters)
        return try await call { dex_search_json($0, Int32(source), Int32(page), query, states) }
    }
    func filters(source: Int) async throws -> [SourceFilter] {
        try await call { dex_filters_json($0, Int32(source)) }
    }
    /// One call per series at a time: a second request for the same series (reopen, pull to refresh) waits for the one in flight,
    /// because new-style sources refuse to run getMangaUpdate twice at once for the same manga.
    func update(source: Int, series: ExternalSeries, chapters: [ExternalChapter]) async throws -> ExternalUpdate {
        let key = "\(source)\n\(series.url)"
        let refreshing = ExternalSources.isLibraryRefresh
        let worker = worker
        let task: Task<ExternalUpdate, Error> = inflight.withLock {
            if let running = $0[key] {
                // The page opened while the Library refresh still waits to ask for this series: ask now.
                if !refreshing { worker.promote(running.ticket) }
                return running.task
            }
            let (j, c) = (json(series), json(chapters))
            let ticket = JobTicket()
            // Inherits `isLibraryRefresh`, so a refresh's call waits in the refresh lane.
            let t = Task { [self] in
                defer { inflight.withLock { $0[key] = nil } }
                return try await call(ticket: ticket) { dex_update_json($0, Int32(source), j, c) } as ExternalUpdate
            }
            $0[key] = Inflight(task: t, ticket: ticket)
            return t
        }
        return try await task.value
    }
    func pages(source: Int, chapter: ExternalChapter) async throws -> [ExternalPage] {
        let j = json(chapter)
        return try await call { dex_pages_json($0, Int32(source), j) }
    }
    /// A source may keep a stable key as the address and serve the page elsewhere: Asura Scans keeps `/series/<slug>`
    /// and serves `/comics/<slug>-<id>`, so the base URL plus the address is a 404.
    func seriesPageURL(source: Int, series: ExternalSeries) async throws -> URL? {
        struct R: Decodable { let url: String }
        let j = json(series)
        let r: R = try await call { dex_manga_url_json($0, Int32(source), j) }
        return SourceLinks.page(base: "", path: r.url)
    }
    func image(source: Int, page: ExternalPage) async throws -> Data {
        struct R: Decodable { let body_b64: String }
        let r: R = try await call(background: true) { dex_image_json($0, Int32(source), page.url, page.image_url) }
        guard let d = Data(base64Encoded: r.body_b64) else { throw ExternalSourceError.failed("unreadable image") }
        return d
    }
}

/// Largest response handed to a source, so a huge body never reaches the interpreter.
// shortcut: checked after the download finishes; stream with a delegate if large responses ever hurt memory.
private let maxBody = 32 << 20

/// The pointer `dex_set_http` hands back to the callback: this package's jar and this call's trace.
final class EngineBridge: @unchecked Sendable {
    let packageID: String
    let trace = EngineCallTrace()
    init(packageID: String) { self.packageID = packageID }
}

/// Runs on the dexvm thread, which is never the main thread.
// shortcut: blocks the dexvm thread with a semaphore per request; replace with an async bridge if the interpreter ever supports suspension.
private let httpCallback: DexHttpCallback = { user, reqJSON in
    let bridge = user.map { Unmanaged<EngineBridge>.fromOpaque($0).takeUnretainedValue() }
    let req = (try? JSONSerialization.jsonObject(with: Data(String(cString: reqJSON!).utf8))) as? [String: Any] ?? [:]
    nonisolated(unsafe) var out: [String: Any] = ["code": 0, "message": "bad request", "headers": [], "body_b64": NSNull()]
    // Only web requests; file:, data: and custom schemes stay off limits.
    let url: URL? = (req["url"] as? String).flatMap { URL(string: $0) }.flatMap { ["http", "https"].contains($0.scheme?.lowercased()) ? $0 : nil }
    // Nor this device or the local network (the user's router, NAS and own servers), as for novel plugins. Redirects there
    // are refused by the package's session (WebCheck.session).
    if let url, NovelPluginFetch.isLocal(url) {
        out["message"] = "Sources can’t reach this device or your local network."
    } else if let url {
        var r = URLRequest(url: url)
        r.httpMethod = req["method"] as? String ?? "GET"
        let headers = (req["headers"] as? [[String]] ?? []).filter { $0.count == 2 }
        // One User-Agent only: this package's browser agent, once a check has bound this host, otherwise the source's own.
        let suggestedUA = headers.last { $0[0].caseInsensitiveCompare("User-Agent") == .orderedSame }?[1]
        let packageID = bridge?.packageID ?? ""
        let agent = WebCheck.userAgent(forPackage: packageID, host: url.host ?? "", suggested: suggestedUA)
        let replaced = suggestedUA.map { $0 != agent } ?? false
        for h in headers where h[0].caseInsensitiveCompare("User-Agent") != .orderedSame {
            if EngineUserAgent.keepsHeader(h[0], agentReplaced: replaced) { r.addValue(h[1], forHTTPHeaderField: h[0]) }
        }
        r.setValue(agent, forHTTPHeaderField: "User-Agent")
        if let b = req["body"] as? String { r.httpBody = Data(b.utf8) }
        let sem = DispatchSemaphore(value: 0)
        WebCheck.session(for: packageID).dataTask(with: r) { data, resp, error in
            if let data, data.count > maxBody {
                out["message"] = "response too large"
            } else if let http = resp as? HTTPURLResponse {
                let pairs: [(String, String)] = http.allHeaderFields.compactMap { k, v in
                    guard let name = k as? String, let value = v as? String else { return nil }
                    return (name, value)
                }
                let body = data ?? Data()
                if CloudflareChallenge.isChallenge(status: http.statusCode, headers: Dictionary(pairs, uniquingKeysWith: { a, _ in a }), body: body) {
                    // The page that challenged, after redirects: the browser must earn the clearance on that host, or
                    // the cookie lands on the old host and the engine is challenged again where the redirect ends.
                    let challenged = http.url ?? url
                    if let host = challenged.host, host.lowercased() != url.host?.lowercased() {
                        // The redirect kept this agent, so the browser must use it on the new host too.
                        _ = WebCheck.userAgent(forPackage: packageID, host: host, suggested: agent)
                    }
                    bridge?.trace.note(challenged)
                }
                out = [
                    "code": http.statusCode,
                    "message": HTTPURLResponse.localizedString(forStatusCode: http.statusCode),
                    "headers": pairs.map { [$0.0, $0.1] },
                    "body_b64": body.base64EncodedString(),
                    // Where redirects ended, so `response.request.url` is the final URL as in okhttp.
                    "url": http.url?.absoluteString ?? "",
                ]
            } else {
                out["message"] = error?.localizedDescription ?? "no response"
                if let ns = error as NSError?, EngineOffline.isPhoneOffline(domain: ns.domain, code: ns.code) {
                    bridge?.trace.noteOffline()
                }
            }
            sem.signal()
        }.resume()
        sem.wait()
    }
    let data = (try? JSONSerialization.data(withJSONObject: out)) ?? Data("{}".utf8)
    return strdup(String(decoding: data, as: UTF8.self))
}
