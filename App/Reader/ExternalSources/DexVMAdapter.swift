import DexVM
import Foundation
import ReaderCore
import os

/// One dexvm engine and the thread that owns it. dexvm is not thread-safe and recurses deeply, so an engine is only ever
/// touched by its lane's own big-stack thread; the APK is opened there by the lane's first call.
private final class EngineLane: @unchecked Sendable {
    let apkPath: String
    /// This package's cookie jar (shared with every lane of the package) and this lane's challenge trace.
    let bridge: EngineBridge
    private var engine: OpaquePointer? // lane thread only

    init(apkPath: String, packageID: String) {
        self.apkPath = apkPath
        bridge = EngineBridge(packageID: packageID)
    }

    /// Lane thread only.
    func opened() -> Result<OpaquePointer, ExternalSourceError> {
        if let engine { return .success(engine) }
        var err: UnsafeMutablePointer<CChar>?
        guard let e = dex_open(apkPath, &err) else {
            let msg = err.map { String(cString: $0) } ?? "unknown"
            err.map { dex_free_string($0) }
            return .failure(.failed("couldn't open it (\(msg))"))
        }
        dex_set_http(e, httpCallback, Unmanaged.passUnretained(bridge).toOpaque())
        // A request the source sent without an agent gets the in-app browser's, as mihon's default agent, before the
        // source's own interceptors run: they add the headers that browser sends (Accept, Sec-Fetch-*) only for an agent
        // naming one, and Cloudflare challenges a page request without them, even after the check was passed.
        dex_set_user_agent(e, WebCheck.userAgent)
        // A fresh engine knows no sources yet; the indexes the app holds stay valid because this answers the same way each time.
        dex_sources_json(e).map { dex_free_string($0) }
        engine = e
        return .success(e)
    }

    /// Lane thread only. Drops the engine so the next call reopens the APK with fresh source instances.
    func reset() {
        if let engine { dex_close(engine) }
        engine = nil
    }

    /// Lane thread only. True when the source's own pacing (a rate limiter) made the engine wait since the last check.
    func waited() -> Bool {
        guard let engine else { return false }
        return dex_take_slept_ms(engine) > 0
    }

    /// Lane thread only.
    func ask(_ f: (OpaquePointer) -> UnsafeMutablePointer<CChar>?) -> Result<String, ExternalSourceError> {
        switch opened() {
        case .failure(let error): return .failure(error)
        case .success(let e):
            guard let p = f(e) else { return .failure(.failed("no answer")) }
            defer { dex_free_string(p) }
            return .success(String(cString: p))
        }
    }
}

/// A job queue served by one or more lanes, each on its own thread. A job runs on whichever lane takes it.
private final class Worker: @unchecked Sendable {
    private let lock = NSCondition()
    private var jobs: [(EngineLane) -> Void] = []
    private var background: [(EngineLane) -> Void] = []

    /// One thread per lane. `name` shows in crash logs and Instruments.
    init(lanes: [EngineLane], name: String) {
        for lane in lanes {
            let t = Thread { [self] in loop(lane) }
            // shortcut: 64 MB stack guessed for the interpreter's recursion depth, measure before shipping.
            t.stackSize = 64 << 20
            t.name = name
            t.start()
        }
    }

    /// Background jobs run only when no other call is waiting.
    func add(background isBackground: Bool = false, _ job: @escaping (EngineLane) -> Void) {
        lock.lock()
        if isBackground { background.append(job) } else { jobs.append(job) }
        lock.signal()
        lock.unlock()
    }

    private func loop(_ lane: EngineLane) {
        while true {
            lock.lock()
            while jobs.isEmpty && background.isEmpty { lock.wait() }
            // Newest background job first: the covers just scrolled into view, not ones requested a screen ago.
            let j = jobs.isEmpty ? background.removeLast() : jobs.removeFirst()
            lock.unlock()
            j(lane)
        }
    }
}

/// One adapter = one APK. Calls run on the package's main lane, one at a time. Images (covers and reader pages) run on a
/// pool of their own lanes, a few at once: they are independent downloads, and one at a time a grid of 20 covers took
/// about four times as long. Every lane shares the package's cookie jar and browser agent (`WebCheck`).
final class DexVMAdapter: ExternalSourceAdapter, @unchecked Sendable {
    /// Images downloaded at once per package. A source's own rate limit lives inside each engine, so this also bounds how
    /// far image traffic can exceed it.
    private static let imageLanes = 3
    private let lanes: [EngineLane]
    private let imageLanes: [EngineLane]
    private let worker: Worker
    private let imageWorker: Worker
    private let inflight = OSAllocatedUnfairLock(initialState: [String: Task<ExternalUpdate, Error>]())
    /// Set once the source's own rate limiter has made any lane wait. A limiter lives inside each engine and cannot be
    /// shared, so from then on this package's images run on the main lane, one at a time, as the source asks: the pool
    /// would otherwise send it up to `imageLanes` times its declared rate (Asura Scans paces pages at 2 per 2 s).
    private let paced = OSAllocatedUnfairLock(initialState: false)
    /// When a call someone is waiting on (not `ExternalSources.inBackground`) last went in or came back.
    private let lastAsked = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
    /// How long the package must go unasked before `waitUntilIdle` returns. A screen asks in short runs (a series page,
    /// then its chapter's pages; a source's list, then its filters) with a few seconds between, and a refresh call that
    /// slipped into such a gap held the main lane up to 1.5 s and spent the source's rate limit before the reader's
    /// next call.
    private let idleAfter: Duration

    init(apkPath: String, packageID: String? = nil, idleAfter: Duration = .seconds(3)) {
        self.idleAfter = idleAfter
        let id = packageID ?? URL(fileURLWithPath: apkPath).deletingPathExtension().lastPathComponent
        lanes = [EngineLane(apkPath: apkPath, packageID: id)]
        imageLanes = (0..<Self.imageLanes).map { _ in EngineLane(apkPath: apkPath, packageID: id) }
        worker = Worker(lanes: lanes, name: "dexvm")
        imageWorker = Worker(lanes: imageLanes, name: "dexvm-images")
    }

    deinit {
        // One closing job per lane: each thread closes its own engine and exits, so no engine outlives its thread.
        for (queue, count) in [(worker, lanes.count), (imageWorker, imageLanes.count)] {
            for _ in 0..<count { queue.add { lane in lane.reset(); Thread.exit() } }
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

    /// The Library refresh calls this before each series. A call on the main lane can't be stopped once it starts, so
    /// the refresh waits for a pause in the reader's own calls instead of queueing between them.
    func waitUntilIdle() async {
        while !Task.isCancelled, let last = lastAsked.withLock({ $0 }), last + idleAfter > .now {
            try? await Task.sleep(until: last + idleAfter, clock: .continuous)
        }
    }

    private func call<T: Decodable>(images: Bool = false, _ f: @escaping (OpaquePointer) -> UnsafeMutablePointer<CChar>?) async throws -> T {
        // Images run on their own lanes, so only main-lane calls hold the refresh back.
        let asked = !images && !ExternalSources.inBackground
        if asked { lastAsked.withLock { $0 = .now } }
        defer { if asked { lastAsked.withLock { $0 = .now } } }
        let job = Once<String>()
        let timedOut = OSAllocatedUnfairLock(initialState: false)
        let raw = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                job.wait(cont)
                // Images take the pool until the source shows it paces requests, then queue behind the main lane's calls.
                let pooled = images && !self.paced.withLock { $0 }
                (pooled ? imageWorker : worker).add(background: images) { lane in
                    // Skipped if the caller already left (a cover scrolled away); the time limit starts only now.
                    guard !job.isFinished else { return }
                    // This call's trace only. Every lane has its own.
                    lane.bridge.trace.begin()
                    Task {
                        try? await Task.sleep(for: .seconds(ExternalSources.callTimeout))
                        if !job.isFinished { timedOut.withLock { $0 = true } }
                        job.finish(.failure(ExternalSourceError.timeout))
                    }
                    var answer = lane.ask(f)
                    // A source's own in-flight guard stays set if an earlier call never finished it; only a fresh instance clears it.
                    if case .success(let s) = answer, s.contains("must not be called concurrently") { lane.reset(); answer = lane.ask(f) }
                    if lane.waited() { self.paced.withLock { $0 = true } }
                    // Read the trace here, before the caller resumes. A recovered success is left alone.
                    let challenge = lane.bridge.trace.take()
                    let offline = lane.bridge.trace.takeOffline()
                    if let blocked = EngineCallResult.botCheckURL(callFailed: Self.callFailed(answer), challenge: challenge) {
                        answer = .failure(.botCheck(url: blocked, packageID: lane.bridge.packageID))
                    } else if offline, Self.callFailed(answer) {
                        // Only the bridge saw the URLError, so only it can tell "no connection" from "site down".
                        answer = .failure(.offline(detail: Self.errorText(answer)))
                    }
                    // The time limit fired while the source was still running: the call has now finished, so start clean.
                    // A caller that only left (backed out of a screen) is not a reason: reopening the APK made the
                    // next screen wait for it.
                    let abandoned = timedOut.withLock { $0 }
                    job.finish(answer.mapError { $0 as Error })
                    if abandoned && !images { lane.reset() }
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
        let task: Task<ExternalUpdate, Error> = inflight.withLock {
            if let t = $0[key] { return t }
            let (j, c) = (json(series), json(chapters))
            let t = Task { [self] in
                defer { inflight.withLock { $0[key] = nil } }
                return try await call { dex_update_json($0, Int32(source), j, c) } as ExternalUpdate
            }
            $0[key] = t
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
        let r: R = try await call(images: true) { dex_image_json($0, Int32(source), page.url, page.image_url) }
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
        var suggestedUA: String?
        for h in req["headers"] as? [[String]] ?? [] where h.count == 2 {
            // One User-Agent only: this package's browser agent, once a check has bound this host, otherwise the source's own.
            if h[0].caseInsensitiveCompare("User-Agent") == .orderedSame { suggestedUA = h[1] }
            else { r.addValue(h[1], forHTTPHeaderField: h[0]) }
        }
        let packageID = bridge?.packageID ?? ""
        let agent = WebCheck.userAgent(forPackage: packageID, host: url.host ?? "", suggested: suggestedUA)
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
