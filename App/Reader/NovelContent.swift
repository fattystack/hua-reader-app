import Foundation
import ReaderCore

/// One file the novel reader's web view asked for.
struct NovelResource: Sendable {
    var data: Data
    var mimeType: String
}

/// Where the novel reader's pages come from: an EPUB's archive, or chapters a plugin fetches from a site.
protocol NovelContent: Sendable {
    func resource(at path: String) async throws -> NovelResource
    /// Sent with every response, so the page can do only what this kind of book needs.
    var contentSecurityPolicy: String { get }
    /// Starts loading these paths ahead of time, so opening them later is instant. Content already local ignores it.
    func prefetch(paths: [String])
}

extension NovelContent {
    func prefetch(paths: [String]) {}
}

/// An imported EPUB, read straight out of its archive.
struct EPUBContent: NovelContent {
    let archive: EPUBArchive

    var contentSecurityPolicy: String {
        "default-src \(NovelWebView.scheme): data: blob: 'unsafe-inline'; script-src 'none'; connect-src 'none'; form-action 'none'"
    }

    func resource(at path: String) async throws -> NovelResource {
        let archive = archive
        let data = try await Task.detached(priority: .userInitiated) { try archive.data(at: path) }.value
        return NovelResource(data: data, mimeType: EPUB.mimeType(forPath: path))
    }
}

/// A novel from a plugin. Chapter `i` is served as `chapter/<i>.html`. A downloaded chapter comes off the device;
/// any other is fetched by the plugin from the site, once: a prefetch and the page asking for the same chapter share
/// one request. Images in the text load from the web, since that is where a site's chapters keep them. Scripts still
/// never run.
final class PluginNovelContent: NovelContent, @unchecked Sendable {
    let pluginID: String
    private let novelKey: String
    private let chapters: [NovelPluginChapter]
    private let lock = NSLock()
    /// The last few chapters, so stepping back and forth (and prefetched ones) do not ask the site again.
    private var cache: [Int: String] = [:]
    private var order: [Int] = []
    private var inflight: [Int: Task<String, any Error>] = [:]

    init(pluginID: String, novelPath: String, chapters: [NovelPluginChapter]) {
        self.pluginID = pluginID
        self.novelKey = NovelChapterStore.novelKey(pluginID: pluginID, novelPath: novelPath)
        self.chapters = chapters
    }

    static func path(forChapter index: Int) -> String { "chapter/\(index).html" }

    static func index(ofPath path: String) -> Int? {
        guard path.hasPrefix("chapter/"), path.hasSuffix(".html") else { return nil }
        return Int(path.dropFirst("chapter/".count).dropLast(".html".count))
    }

    /// A chapter's images load straight from the site, outside the app's network guard. Plain http is left out: App
    /// Transport Security already blocks it except on the local network, so allowing it only let a chapter make the
    /// reader request things from this device or the user's network (a router, a NAS).
    var contentSecurityPolicy: String {
        "default-src 'none'; img-src https: data:; style-src 'unsafe-inline'; font-src data:; media-src https:; script-src 'none'; connect-src 'none'; form-action 'none'"
    }

    func resource(at path: String) async throws -> NovelResource {
        guard let index = Self.index(ofPath: path), chapters.indices.contains(index) else { throw URLError(.fileDoesNotExist) }
        let chapter = chapters[index]
        let html: String
        do {
            html = NovelPluginChapterPage.html(title: chapter.name, body: try await body(index))
        } catch {
            // A page the reader can show, with the reason, rather than a blank screen. It is not cached, so the next
            // open tries again.
            let reason = error.localizedDescription
            html = NovelPluginChapterPage.html(
                title: chapter.name,
                body: "<h2>Couldn’t load this chapter</h2><p>\(Self.escape(reason))</p><p>Go back and open it again to retry.</p>"
            )
        }
        return NovelResource(data: Data(html.utf8), mimeType: "text/html")
    }

    func prefetch(paths: [String]) {
        for path in paths {
            guard let index = Self.index(ofPath: path), chapters.indices.contains(index) else { continue }
            Task.detached(priority: .utility) { [self] in _ = try? await body(index) }
        }
    }

    /// The chapter's text: from memory, the device, a request already running, or a new request.
    private func body(_ index: Int) async throws -> String {
        let chapter = chapters[index]
        let task: Task<String, any Error> = lock.withLock {
            if let cached = cache[index] { return Task<String, any Error> { cached } }
            if let running = inflight[index] { return running }
            let pluginID = pluginID
            let novelKey = novelKey
            let running = Task<String, any Error> {
                if let saved = NovelChapterStore.read(novelKey: novelKey, chapterPath: chapter.path) { return saved }
                return try await NovelPluginRuntime.shared.chapter(pluginID, path: chapter.path)
            }
            inflight[index] = running
            return running
        }
        do {
            let body = try await task.value
            store(index, body)
            return body
        } catch {
            lock.withLock { inflight[index] = nil }
            throw error
        }
    }

    private func store(_ index: Int, _ body: String) {
        lock.lock()
        defer { lock.unlock() }
        inflight[index] = nil
        cache[index] = body
        order.removeAll { $0 == index }
        order.append(index)
        while order.count > 8 { cache[order.removeFirst()] = nil }
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
