import DexVM
import Foundation

/// The job queue the dexvm thread owns, so the thread never touches a freed engine.
private final class Worker: @unchecked Sendable {
    private let lock = NSCondition()
    private var jobs: [() -> Void] = []

    func add(_ job: @escaping () -> Void) {
        lock.lock(); jobs.append(job); lock.signal(); lock.unlock()
    }

    func loop() {
        while true {
            lock.lock()
            while jobs.isEmpty { lock.wait() }
            let j = jobs.removeFirst()
            lock.unlock()
            j()
        }
    }
}

/// One adapter = one APK. dexvm is not thread-safe and recurses deeply, so every call runs on one dedicated
/// big-stack thread; the APK is opened on that thread by the first call.
// shortcut: dexvm opens the APK with every sandbox permission (no filesystem/process/env limits in the FFI yet); restrict in dexvm-ffi before shipping.
final class DexVMAdapter: ExternalSourceAdapter, @unchecked Sendable {
    private let apkPath: String
    private let worker = Worker()
    private var engine: OpaquePointer? // worker thread only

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
        engine = e
        return .success(e)
    }

    private func call<T: Decodable>(_ f: @escaping (OpaquePointer) -> UnsafeMutablePointer<CChar>?) async throws -> T {
        let raw: Result<String, ExternalSourceError> = await withCheckedContinuation { cont in
            worker.add {
                switch self.opened() {
                case .failure(let error): cont.resume(returning: .failure(error))
                case .success(let e):
                    guard let p = f(e) else { cont.resume(returning: .failure(.failed("no answer"))); return }
                    cont.resume(returning: .success(String(cString: p)))
                    dex_free_string(p)
                }
            }
        }
        let data = Data(try raw.get().utf8)
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let e = obj["error"] as? String {
            throw ExternalSourceError.failed(e)
        }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw ExternalSourceError.failed("unreadable answer") }
    }

    private func json<T: Encodable>(_ v: T) -> String { (try? JSONEncoder().encode(v)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}" }

    func sources() async throws -> [ExternalSourceInfo] {
        struct Raw: Decodable { let index: Int; let name: String; let lang: String }
        let raw: [Raw] = try await call { dex_sources_json($0) }
        return raw.map { ExternalSourceInfo(index: $0.index, name: $0.name, lang: $0.lang) }
    }
    func popular(source: Int, page: Int) async throws -> ExternalSeriesPage {
        try await call { dex_popular_json($0, Int32(source), Int32(page)) }
    }
    func search(source: Int, page: Int, query: String) async throws -> ExternalSeriesPage {
        try await call { dex_search_json($0, Int32(source), Int32(page), query) }
    }
    func details(source: Int, series: ExternalSeries) async throws -> ExternalSeries {
        let j = json(series)
        return try await call { dex_details_json($0, Int32(source), j) }
    }
    func chapters(source: Int, series: ExternalSeries) async throws -> [ExternalChapter] {
        let j = json(series)
        return try await call { dex_chapters_json($0, Int32(source), j) }
    }
    func pages(source: Int, chapter: ExternalChapter) async throws -> [ExternalPage] {
        let j = json(chapter)
        return try await call { dex_pages_json($0, Int32(source), j) }
    }
    func image(source: Int, page: ExternalPage) async throws -> Data {
        struct R: Decodable { let body_b64: String }
        let r: R = try await call { dex_image_json($0, Int32(source), page.url, page.image_url) }
        guard let d = Data(base64Encoded: r.body_b64) else { throw ExternalSourceError.failed("unreadable image") }
        return d
    }
}

private let session: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.timeoutIntervalForRequest = 30
    return URLSession(configuration: c)
}()

/// Runs on the dexvm thread, which is never the main thread.
// shortcut: blocks the dexvm thread with a semaphore per request; replace with an async bridge if the interpreter ever supports suspension.
private let httpCallback: DexHttpCallback = { _, reqJSON in
    let req = (try? JSONSerialization.jsonObject(with: Data(String(cString: reqJSON!).utf8))) as? [String: Any] ?? [:]
    nonisolated(unsafe) var out: [String: Any] = ["code": 0, "message": "bad request", "headers": [], "body_b64": NSNull()]
    if let s = req["url"] as? String, let url = URL(string: s) {
        var r = URLRequest(url: url)
        r.httpMethod = req["method"] as? String ?? "GET"
        for h in req["headers"] as? [[String]] ?? [] where h.count == 2 { r.addValue(h[1], forHTTPHeaderField: h[0]) }
        if let b = req["body"] as? String { r.httpBody = Data(b.utf8) }
        let sem = DispatchSemaphore(value: 0)
        session.dataTask(with: r) { data, resp, error in
            if let http = resp as? HTTPURLResponse {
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
