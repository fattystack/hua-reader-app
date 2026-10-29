import DexVM
import Foundation
import os

/// The job queue the dexvm thread owns, so the thread never touches a freed engine.
private final class Worker: @unchecked Sendable {
    private let lock = NSCondition()
    private var jobs: [() -> Void] = []
    private var background: [() -> Void] = []

    /// Background jobs (images) run only when no other call is waiting.
    func add(background isBackground: Bool = false, _ job: @escaping () -> Void) {
        lock.lock()
        if isBackground { background.append(job) } else { jobs.append(job) }
        lock.signal()
        lock.unlock()
    }

    func loop() {
        while true {
            lock.lock()
            while jobs.isEmpty && background.isEmpty { lock.wait() }
            let j = jobs.isEmpty ? background.removeFirst() : jobs.removeFirst()
            lock.unlock()
            j()
        }
    }
}

/// One adapter = one APK. dexvm is not thread-safe and recurses deeply, so every call runs on one dedicated
/// big-stack thread; the APK is opened on that thread by the first call.
final class DexVMAdapter: ExternalSourceAdapter, @unchecked Sendable {
    private let apkPath: String
    private let worker = Worker()
    private var engine: OpaquePointer? // worker thread only
    private let inflight = OSAllocatedUnfairLock(initialState: [String: Task<ExternalUpdate, Error>]())

    init(apkPath: String) {
        self.apkPath = apkPath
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
        dex_set_http(e, httpCallback, nil)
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

    private func call<T: Decodable>(background: Bool = false, _ f: @escaping (OpaquePointer) -> UnsafeMutablePointer<CChar>?) async throws -> T {
        let job = Once<String>()
        let raw = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                job.wait(cont)
                worker.add(background: background) {
                    // Skipped if the caller already left (a cover scrolled away); the time limit starts only now.
                    guard !job.isFinished else { return }
                    Task {
                        try? await Task.sleep(for: .seconds(ExternalSources.callTimeout))
                        job.finish(.failure(ExternalSourceError.timeout))
                    }
                    var answer = self.ask(f)
                    // A source's own in-flight guard stays set if an earlier call never finished it; only a fresh instance clears it.
                    if case .success(let s) = answer, s.contains("must not be called concurrently") { self.reset(); answer = self.ask(f) }
                    // The limit fired or the caller left while the source was still running: the call has now finished, so start clean.
                    let abandoned = job.isFinished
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
        struct Raw: Decodable { let index: Int; let name: String; let lang: String; let base_url: String? }
        let raw: [Raw] = try await call { dex_sources_json($0) }
        return raw.map { ExternalSourceInfo(index: $0.index, name: $0.name, lang: $0.lang, baseURL: $0.base_url ?? "") }
    }
    func popular(source: Int, page: Int) async throws -> ExternalSeriesPage {
        try await call { dex_popular_json($0, Int32(source), Int32(page)) }
    }
    func latest(source: Int, page: Int) async throws -> ExternalSeriesPage {
        try await call { dex_latest_json($0, Int32(source), Int32(page)) }
    }
    func search(source: Int, page: Int, query: String) async throws -> ExternalSeriesPage {
        try await call { dex_search_json($0, Int32(source), Int32(page), query) }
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

/// Engine HTTP: the web check's cookies and user agent, so a passed check clears the retry. A source's own User-Agent wins.
let engineSession: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.timeoutIntervalForRequest = 30
    c.httpCookieStorage = WebCheck.cookies
    c.httpAdditionalHeaders = ["User-Agent": WebCheck.userAgent]
    return URLSession(configuration: c)
}()

/// Runs on the dexvm thread, which is never the main thread.
// shortcut: blocks the dexvm thread with a semaphore per request; replace with an async bridge if the interpreter ever supports suspension.
// shortcut: one cookie store shared by every package; give each its own session if a source's cookies clash with another's.
private let httpCallback: DexHttpCallback = { _, reqJSON in
    let req = (try? JSONSerialization.jsonObject(with: Data(String(cString: reqJSON!).utf8))) as? [String: Any] ?? [:]
    nonisolated(unsafe) var out: [String: Any] = ["code": 0, "message": "bad request", "headers": [], "body_b64": NSNull()]
    // Only web requests; file:, data: and custom schemes stay off limits.
    if let s = req["url"] as? String, let url = URL(string: s), ["http", "https"].contains(url.scheme?.lowercased()) {
        var r = URLRequest(url: url)
        r.httpMethod = req["method"] as? String ?? "GET"
        for h in req["headers"] as? [[String]] ?? [] where h.count == 2 { r.addValue(h[1], forHTTPHeaderField: h[0]) }
        if let b = req["body"] as? String { r.httpBody = Data(b.utf8) }
        let sem = DispatchSemaphore(value: 0)
        engineSession.dataTask(with: r) { data, resp, error in
            if let data, data.count > maxBody {
                out["message"] = "response too large"
            } else if let http = resp as? HTTPURLResponse {
                out = [
                    "code": http.statusCode,
                    "message": HTTPURLResponse.localizedString(forStatusCode: http.statusCode),
                    "headers": http.allHeaderFields.compactMap { k, v in (k as? String).flatMap { k in (v as? String).map { [k, $0] } } },
                    "body_b64": (data ?? Data()).base64EncodedString(),
                ]
            } else {
                out["message"] = error?.localizedDescription ?? "no response"
            }
            sem.signal()
        }.resume()
        sem.wait()
    }
    let data = (try? JSONSerialization.data(withJSONObject: out)) ?? Data("{}".utf8)
    return strdup(String(decoding: data, as: UTF8.self))
}
