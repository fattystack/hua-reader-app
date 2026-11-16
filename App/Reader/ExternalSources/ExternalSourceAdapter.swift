import Foundation
import ReaderCore

/// Opaque JSON a source attaches to a series or chapter; it must round-trip untouched.
enum ExternalMemo: Codable, Sendable, Hashable {
    case null, bool(Bool), num(Double), str(String), arr([ExternalMemo]), obj([String: ExternalMemo])
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .num(v) }
        else if let v = try? c.decode(String.self) { self = .str(v) }
        else if let v = try? c.decode([ExternalMemo].self) { self = .arr(v) }
        else { self = .obj(try c.decode([String: ExternalMemo].self)) }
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

/// One source inside a package (a package can hold one per language).
struct ExternalSourceInfo: Codable, Sendable, Hashable, Identifiable {
    let index: Int
    let name: String
    let lang: String
    /// The source's own site, when the engine reported one.
    var baseURL: String = ""
    /// The source has a Latest list (`supportsLatest`). The browse screen offers the Latest chip only then, as mihon does.
    var supportsLatest = true
    var id: Int { index }

    private enum CodingKeys: String, CodingKey { case index, name, lang, baseURL, supportsLatest }
    init(index: Int, name: String, lang: String, baseURL: String = "", supportsLatest: Bool = true) {
        self.index = index
        self.name = name
        self.lang = lang
        self.baseURL = baseURL
        self.supportsLatest = supportsLatest
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = try c.decode(Int.self, forKey: .index)
        name = try c.decode(String.self, forKey: .name)
        lang = try c.decode(String.self, forKey: .lang)
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        supportsLatest = try c.decodeIfPresent(Bool.self, forKey: .supportsLatest) ?? true
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(index, forKey: .index)
        try c.encode(name, forKey: .name)
        try c.encode(lang, forKey: .lang)
        try c.encode(baseURL, forKey: .baseURL)
        try c.encode(supportsLatest, forKey: .supportsLatest)
    }
}

struct ExternalSeries: Codable, Sendable, Hashable, Identifiable {
    var title = "", author = "", artist = "", description = "", genre = ""
    var status = 0
    var thumbnail_url = "", url = ""
    var memo: ExternalMemo?
    var id: String { url }
}

/// A series' details and chapters, read together because new-style sources give both from one call.
struct ExternalUpdate: Codable, Sendable {
    let manga: ExternalSeries
    let chapters: [ExternalChapter]
}

struct ExternalSeriesPage: Codable, Sendable {
    let has_next: Bool
    let mangas: [ExternalSeries]
}

struct ExternalChapter: Codable, Sendable, Hashable {
    let name: String
    let url: String
    let date_upload: Int64
    let scanlator: String
    var memo: ExternalMemo?
}

struct ExternalPage: Codable, Sendable, Hashable {
    let index: Int
    let name: String
    let url: String
    let image_url: String
}

struct ExternalSourceError: LocalizedError, Sendable {
    let message: String
    /// The engine's technical message, shown behind a Details button.
    var detail: String?
    /// The page to open when the source is behind a bot check. Nil for every other failure.
    var checkURL: URL?
    /// The package whose jar should receive the clearance. Nil for every other failure.
    var packageID: String?
    /// True when the request never reached the site: no Wi-Fi or cellular, or the connection dropped.
    var isOffline = false
    var errorDescription: String? { message }

    static let offlineMessage = "No internet connection. Downloaded chapters still open."

    static let timeout = ExternalSourceError(message: "This source isn't responding.")

    /// One line for the error screen. The raw engine text stays in `detail` for the Details button.
    /// HTTP 403/503 (and a captcha wall) name the status. A GraphQL or JSON failure from the extension
    /// itself is called out as an upstream break. Anything else keeps the exception class and message.
    static func failed(_ raw: String) -> ExternalSourceError {
        let full = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = full.split(whereSeparator: \.isNewline).first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        let reason = first.count > 180 ? String(first.prefix(180)) + "…" : first
        let message: String
        if let code = blockingCode(full) {
            message = "This site is blocking the app (HTTP \(code))"
        } else if upstreamBroken(full) {
            message = reason.isEmpty
                ? "This source is broken right now, try updating the extension."
                : "This source is broken right now, try updating the extension. \(reason)"
        } else {
            message = reason.isEmpty ? "This source ran into a problem." : "This source ran into a problem: \(reason)"
        }
        return ExternalSourceError(message: message, detail: full.isEmpty ? nil : full)
    }

    private static func blockingCode(_ text: String) -> Int? {
        let lower = text.lowercased()
        if lower.contains("solve captcha") { return 403 }
        for code in [403, 503] {
            if lower.contains("http \(code)") || lower.contains("http error \(code)") || lower.contains("status \(code)") {
                return code
            }
        }
        return nil
    }

    /// A call whose request failed because the phone has no connection. The bridge decides, from the URLError;
    /// "HTTP 0" alone also means a site that is down, so the engine's text is never used to decide.
    static func offline(detail: String?) -> ExternalSourceError {
        ExternalSourceError(message: offlineMessage, detail: detail, isOffline: true)
    }

    /// The extension parsed a response it no longer understands. Engine gaps stay on the generic line.
    private static func upstreamBroken(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.contains("resolution error") || lower.contains("panic inside") || lower.contains("class not found")
            || lower.contains("missing method") || lower.contains("no such method") {
            return false
        }
        return lower.contains("graphql") || lower.contains("unexpected json") || lower.contains("serializationexception")
    }
    static func botCheck(url: URL, packageID: String) -> ExternalSourceError {
        ExternalSourceError(
            message: "This site wants to check you're human", detail: url.absoluteString, checkURL: url, packageID: packageID
        )
    }
    static func of(_ error: Error) -> ExternalSourceError {
        if let known = error as? ExternalSourceError { return known }
        let ns = error as NSError
        // Only the phone's own connection: a site that is down or unreachable is not "No internet".
        if EngineOffline.isPhoneOffline(domain: ns.domain, code: ns.code) { return .offline(detail: error.localizedDescription) }
        return ExternalSourceError(message: error.localizedDescription)
    }
}

/// What the app needs from one installed package. Implemented by the dexvm engine and by a fixture.
protocol ExternalSourceAdapter: Sendable {
    func sources() async throws -> [ExternalSourceInfo]
    func popular(source: Int, page: Int) async throws -> ExternalSeriesPage
    func latest(source: Int, page: Int) async throws -> ExternalSeriesPage
    func search(source: Int, page: Int, query: String) async throws -> ExternalSeriesPage
    /// A search with the source's own filters (`filters(source:)` with states changed). Nil searches with the
    /// source's defaults, as mihon does for a plain search.
    func search(source: Int, page: Int, query: String, filters: [SourceFilter]?) async throws -> ExternalSeriesPage
    /// The source's filters as its `getFilterList()` builds them now. A source that loads its genres on first use
    /// gives them on a later call (mihon's Reset).
    func filters(source: Int) async throws -> [SourceFilter]
    /// `chapters` are the ones saved so far (a source may use them to fetch only what is new).
    func update(source: Int, series: ExternalSeries, chapters: [ExternalChapter]) async throws -> ExternalUpdate
    func pages(source: Int, chapter: ExternalChapter) async throws -> [ExternalPage]
    /// Image bytes fetched the way the source wants them (its own headers).
    func image(source: Int, page: ExternalPage) async throws -> Data
    /// The series' page on the site, as the source builds it (mihon's `getMangaUrl`). Nil leaves it to the base URL
    /// plus `series.url`.
    func seriesPageURL(source: Int, series: ExternalSeries) async throws -> URL?
    /// Returns once nobody has been waiting on this package for a moment. Work nobody is looking at (the Library
    /// refresh) asks before each call, so it doesn't sit between the reader's calls.
    func waitUntilIdle() async
}

extension ExternalSourceAdapter {
    /// Adapters without filters search with the query alone and offer no Filter chip.
    func search(source: Int, page: Int, query: String, filters: [SourceFilter]?) async throws -> ExternalSeriesPage {
        try await search(source: source, page: page, query: query)
    }
    func filters(source: Int) async throws -> [SourceFilter] { [] }
    func seriesPageURL(source: Int, series: ExternalSeries) async throws -> URL? { nil }
    func waitUntilIdle() async {}
}

/// Installed packages, reduced to plain values for use off the main actor.
struct ExternalPackage: Sendable, Hashable, Identifiable {
    let pkg: String
    let name: String
    let lang: String
    let sourceCount: Int
    let icon: URL?
    /// The icon saved from the APK at install; works offline.
    let iconFile: URL
    var id: String { pkg }

    init(_ record: InstalledExtensionRecord) {
        pkg = record.pkg
        name = record.name
        lang = record.lang
        sourceCount = record.sourceCount
        icon = URL(string: record.iconURL) ?? URL(string: record.repoURL).map { ExternalSource.iconURL(record.pkg, repoIndex: $0) }
        iconFile = ExternalSources.root.appending(path: "\(record.pkg)/icon.png")
    }
}

/// Wraps another adapter: every call runs with a time limit and reports `ExternalSourceError` only.
struct TimedAdapter: ExternalSourceAdapter {
    let base: any ExternalSourceAdapter
    var seconds: TimeInterval = ExternalSources.callTimeout

    private func run<T: Sendable>(_ op: @escaping @Sendable (any ExternalSourceAdapter) async throws -> T) async throws -> T {
        let base = base
        return try await ExternalSources.withTimeout(seconds) { try await op(base) }
    }

    func sources() async throws -> [ExternalSourceInfo] { try await run { try await $0.sources() } }
    func popular(source: Int, page: Int) async throws -> ExternalSeriesPage { try await run { try await $0.popular(source: source, page: page) } }
    func latest(source: Int, page: Int) async throws -> ExternalSeriesPage { try await run { try await $0.latest(source: source, page: page) } }
    func search(source: Int, page: Int, query: String) async throws -> ExternalSeriesPage {
        try await run { try await $0.search(source: source, page: page, query: query) }
    }
    func search(source: Int, page: Int, query: String, filters: [SourceFilter]?) async throws -> ExternalSeriesPage {
        try await run { try await $0.search(source: source, page: page, query: query, filters: filters) }
    }
    func filters(source: Int) async throws -> [SourceFilter] { try await run { try await $0.filters(source: source) } }
    func update(source: Int, series: ExternalSeries, chapters: [ExternalChapter]) async throws -> ExternalUpdate {
        try await run { try await $0.update(source: source, series: series, chapters: chapters) }
    }
    func pages(source: Int, chapter: ExternalChapter) async throws -> [ExternalPage] { try await run { try await $0.pages(source: source, chapter: chapter) } }
    func image(source: Int, page: ExternalPage) async throws -> Data { try await run { try await $0.image(source: source, page: page) } }
}

extension ExternalSources {
    static let callTimeout: TimeInterval = 20

    /// True for calls made by work nobody is waiting on (the Library refresh): they don't count as someone using the
    /// package, so `waitUntilIdle` doesn't wait on them.
    @TaskLocal static var inBackground = false

    /// Runs `op` and gives up after `seconds` or when the caller is cancelled. The abandoned call keeps running until it returns.
    // shortcut: a hung source keeps its thread (and queues later calls behind it); drop the engine and start a fresh one if that ever shows up.
    static func withTimeout<T: Sendable>(_ seconds: TimeInterval, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
        let once = Once<T>()
        let work = Task {
            do { once.finish(.success(try await op())) } catch { once.finish(.failure(error)) }
        }
        let timer = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if once.finish(.failure(ExternalSourceError.timeout)) { work.cancel() }
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { once.wait($0) }
        } onCancel: {
            once.finish(.failure(CancellationError()))
            work.cancel()
        }
    }
}

/// Keeps the first result and hands it to the waiting continuation, whichever comes first; later results are dropped.
final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<T, Error>?
    private var result: Result<T, Error>?

    var isFinished: Bool { lock.withLock { result != nil } }

    func wait(_ c: CheckedContinuation<T, Error>) {
        lock.lock()
        guard let result else { cont = c; lock.unlock(); return }
        lock.unlock()
        c.resume(with: result)
    }

    @discardableResult
    func finish(_ r: Result<T, Error>) -> Bool {
        lock.lock()
        guard result == nil else { lock.unlock(); return false }
        result = r
        let c = cont
        cont = nil
        lock.unlock()
        c?.resume(with: r)
        return true
    }
}

/// One adapter per installed package, created on first use and reused.
actor ExternalSourceRegistry {
    static let shared = ExternalSourceRegistry()
    private var adapters: [String: any ExternalSourceAdapter] = [:]

    func adapter(for pkg: String) -> any ExternalSourceAdapter {
        if let cached = adapters[pkg] { return cached }
        let made: any ExternalSourceAdapter
        #if DEBUG
        if ExternalSourceFixture.isActive { made = TimedAdapter(base: ExternalSourceFixture()); adapters[pkg] = made; return made }
        #endif
        // DexVMAdapter applies the time limit itself, from when its worker starts a call rather than when it was queued.
        made = DexVMAdapter(apkPath: ExternalSources.root.appending(path: "\(pkg)/\(pkg).apk").path, packageID: pkg)
        adapters[pkg] = made
        return made
    }

    /// Drops the engine so the next call reopens the APK (after an update or uninstall).
    func forget(_ pkg: String) { adapters[pkg] = nil }
}
