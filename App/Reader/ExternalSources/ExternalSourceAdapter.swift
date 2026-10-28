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
    var id: Int { index }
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
    var errorDescription: String? { message }

    static let timeout = ExternalSourceError(message: "This source isn't responding.")
    static func failed(_ detail: String) -> ExternalSourceError {
        ExternalSourceError(message: "This source ran into a problem.", detail: detail)
    }
    static func of(_ error: Error) -> ExternalSourceError {
        error as? ExternalSourceError ?? ExternalSourceError(message: error.localizedDescription)
    }
}

/// What the app needs from one installed package. Implemented by the dexvm engine and by a fixture.
/// shortcut: no `latest` call, the dexvm FFI does not expose one yet; add it to dexvm-ffi first.
protocol ExternalSourceAdapter: Sendable {
    func sources() async throws -> [ExternalSourceInfo]
    func popular(source: Int, page: Int) async throws -> ExternalSeriesPage
    func search(source: Int, page: Int, query: String) async throws -> ExternalSeriesPage
    /// `chapters` are the ones saved so far (a source may use them to fetch only what is new).
    func update(source: Int, series: ExternalSeries, chapters: [ExternalChapter]) async throws -> ExternalUpdate
    func pages(source: Int, chapter: ExternalChapter) async throws -> [ExternalPage]
    /// Image bytes fetched the way the source wants them (its own headers).
    func image(source: Int, page: ExternalPage) async throws -> Data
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
    func search(source: Int, page: Int, query: String) async throws -> ExternalSeriesPage {
        try await run { try await $0.search(source: source, page: page, query: query) }
    }
    func update(source: Int, series: ExternalSeries, chapters: [ExternalChapter]) async throws -> ExternalUpdate {
        try await run { try await $0.update(source: source, series: series, chapters: chapters) }
    }
    func pages(source: Int, chapter: ExternalChapter) async throws -> [ExternalPage] { try await run { try await $0.pages(source: source, chapter: chapter) } }
    func image(source: Int, page: ExternalPage) async throws -> Data { try await run { try await $0.image(source: source, page: page) } }
}

extension ExternalSources {
    static let callTimeout: TimeInterval = 20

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
        made = DexVMAdapter(apkPath: ExternalSources.root.appending(path: "\(pkg)/\(pkg).apk").path)
        adapters[pkg] = made
        return made
    }

    /// Drops the engine so the next call reopens the APK (after an update or uninstall).
    func forget(_ pkg: String) { adapters[pkg] = nil }
}
