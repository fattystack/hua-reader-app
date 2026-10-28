import DexVM
import Foundation

// F19 Phase 0 spike: runs a Mihon/Keiyoushi extension APK through the dexvm Rust interpreter.
// Not production code.

struct ESource: Codable, Sendable { let index: Int; let name: String; let lang: String; let base_url: String }
/// Opaque JSON the extension attaches to SManga/SChapter (Keiyoushi 1.6 `memo`); must round-trip untouched.
enum Memo: Codable, Sendable {
    case null, bool(Bool), num(Double), str(String), arr([Memo]), obj([String: Memo])
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .num(v) }
        else if let v = try? c.decode(String.self) { self = .str(v) }
        else if let v = try? c.decode([Memo].self) { self = .arr(v) }
        else { self = .obj(try c.decode([String: Memo].self)) }
    }
    func encode(to e: Encoder) throws {
        var c = e.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .num(let v): try c.encode(v)
        case .str(let v): try c.encode(v)
        case .arr(let v): try c.encode(v)
        case .obj(let v): try c.encode(v)
        }
    }
}

struct EManga: Codable, Sendable {
    var title = "", author = "", artist = "", description = "", genre = ""
    var status = 0
    var thumbnail_url = "", url = ""
    var memo: Memo?
}
struct EMangaPage: Codable, Sendable { let has_next: Bool; let mangas: [EManga] }
struct EChapter: Codable, Sendable { let name: String; let url: String; let date_upload: Int64; let scanlator: String; var memo: Memo? }
struct EPage: Codable, Sendable { let index: Int; let name: String; let url: String; let image_url: String }

struct ExternalSourceError: Error, CustomStringConvertible, Sendable {
    let description: String
}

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

/// One engine = one APK. All dexvm calls run on one dedicated big-stack thread (dexvm is not thread-safe).
final class ExternalSourceEngine: @unchecked Sendable {
    private let worker = Worker()
    private var engine: OpaquePointer?
    private var httpBox: Unmanaged<HTTPBox>?

    /// Log of every HTTP request the extension made: (url, status, bytes, seconds).
    nonisolated(unsafe) private(set) var httpLog: [(url: String, status: Int, bytes: Int, seconds: Double)] = []

    init(apkPath: String) throws {
        let t = Thread { [worker] in worker.loop() }
        // shortcut: 64 MB stack guessed for the interpreter's recursion depth, measure before shipping.
        t.stackSize = 64 << 20
        t.name = "dexvm"
        t.start()
        let result: Result<Void, ExternalSourceError> = runSync {
            var err: UnsafeMutablePointer<CChar>?
            guard let e = dex_open(apkPath, &err) else {
                let msg = err.map { String(cString: $0) } ?? "unknown"
                return .failure(.init(description: "dex_open: \(msg)"))
            }
            self.engine = e
            let box = Unmanaged.passRetained(HTTPBox(owner: self))
            self.httpBox = box
            dex_set_http(e, httpCallback, box.toOpaque())
            return .success(())
        }
        try result.get()
    }

    deinit {
        let e = engine
        let box = httpBox
        worker.add { if let e { dex_close(e) }; box?.release(); Thread.exit() }
    }

    private func runSync<T>(_ f: @escaping () -> T) -> T {
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: T?
        worker.add { out = f(); sem.signal() }
        sem.wait()
        return out!
    }

    private func call<T: Decodable>(_ f: @escaping (OpaquePointer) -> UnsafeMutablePointer<CChar>?) async throws -> T {
        let raw: String = await withCheckedContinuation { cont in
            worker.add {
                guard let e = self.engine, let p = f(e) else { cont.resume(returning: #"{"error":"null"}"#); return }
                cont.resume(returning: String(cString: p))
                dex_free_string(p)
            }
        }
        let data = Data(raw.utf8)
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let e = obj["error"] as? String {
            throw ExternalSourceError(description: e)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func json<T: Encodable>(_ v: T) -> String { String(data: try! JSONEncoder().encode(v), encoding: .utf8)! }

    func sources() async throws -> [ESource] { try await call { dex_sources_json($0) } }
    func popular(source: Int, page: Int) async throws -> EMangaPage {
        try await call { dex_popular_json($0, Int32(source), Int32(page)) }
    }
    func search(source: Int, page: Int, query: String) async throws -> EMangaPage {
        try await call { dex_search_json($0, Int32(source), Int32(page), query) }
    }
    /// Fetches one page image through the extension's imageRequest and the host HTTP callback.
    func image(source: Int, page: EPage) async throws -> Data {
        struct R: Decodable { let body_b64: String }
        let r: R = try await call { dex_image_json($0, Int32(source), page.url, page.image_url) }
        guard let d = Data(base64Encoded: r.body_b64) else { throw ExternalSourceError(description: "bad base64") }
        return d
    }
    func details(source: Int, manga: EManga) async throws -> EManga {
        let j = json(manga)
        return try await call { dex_details_json($0, Int32(source), j) }
    }
    func chapters(source: Int, manga: EManga) async throws -> [EChapter] {
        let j = json(manga)
        return try await call { dex_chapters_json($0, Int32(source), j) }
    }
    func pages(source: Int, chapter: EChapter) async throws -> [EPage] {
        let j = json(chapter)
        return try await call { dex_pages_json($0, Int32(source), j) }
    }

    fileprivate func record(_ url: String, _ status: Int, _ bytes: Int, _ secs: Double) {
        httpLog.append((url, status, bytes, secs))
    }
}

/// Weak, so the retained box does not keep the engine alive.
private final class HTTPBox { weak var owner: ExternalSourceEngine?; init(owner: ExternalSourceEngine) { self.owner = owner } }

private let session: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.timeoutIntervalForRequest = 30
    return URLSession(configuration: c)
}()

/// Runs on the dexvm thread, which is never the main thread.
// shortcut: blocks the dexvm thread with a semaphore per request; fine for a spike, replace with an async bridge if the interpreter ever supports suspension.
private let httpCallback: DexHttpCallback = { user, reqJSON in
    let box = Unmanaged<HTTPBox>.fromOpaque(user!).takeUnretainedValue()
    let req = (try? JSONSerialization.jsonObject(with: Data(String(cString: reqJSON!).utf8))) as? [String: Any] ?? [:]
    var out: [String: Any] = ["code": 0, "message": "bad request", "headers": [], "body_b64": NSNull()]
    if let s = req["url"] as? String, let url = URL(string: s) {
        var r = URLRequest(url: url)
        r.httpMethod = req["method"] as? String ?? "GET"
        for h in req["headers"] as? [[String]] ?? [] where h.count == 2 { r.addValue(h[1], forHTTPHeaderField: h[0]) }
        if let b = req["body"] as? String { r.httpBody = Data(b.utf8) }
        let sem = DispatchSemaphore(value: 0)
        let t0 = Date()
        session.dataTask(with: r) { data, resp, error in
            let secs = Date().timeIntervalSince(t0)
            if let http = resp as? HTTPURLResponse {
                out = [
                    "code": http.statusCode,
                    "message": HTTPURLResponse.localizedString(forStatusCode: http.statusCode),
                    "headers": http.allHeaderFields.compactMap { k, v in (k as? String).flatMap { k in (v as? String).map { [k, $0] } } },
                    "body_b64": (data ?? Data()).base64EncodedString(),
                ]
                box.owner?.record(s, http.statusCode, data?.count ?? 0, secs)
            } else {
                out["message"] = error?.localizedDescription ?? "no response"
                box.owner?.record(s, 0, 0, secs)
            }
            sem.signal()
        }.resume()
        sem.wait()
    }
    let data = (try? JSONSerialization.data(withJSONObject: out)) ?? Data("{}".utf8)
    return strdup(String(decoding: data, as: UTF8.self))
}
