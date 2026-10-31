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

/// A novel from a plugin. Chapter `i` is served as `chapter/<i>.html`; the plugin fetches its HTML from the site.
/// Images in the text load from the web, since that is where a site's chapters keep them. Scripts still never run.
final class PluginNovelContent: NovelContent, @unchecked Sendable {
    let pluginID: String
    private let chapters: [NovelPluginChapter]
    private let lock = NSLock()
    /// The last few chapters, so stepping back and forth does not ask the site again.
    private var cache: [Int: Data] = [:]
    private var order: [Int] = []

    init(pluginID: String, chapters: [NovelPluginChapter]) {
        self.pluginID = pluginID
        self.chapters = chapters
    }

    static func path(forChapter index: Int) -> String { "chapter/\(index).html" }

    var contentSecurityPolicy: String {
        "default-src 'none'; img-src https: http: data:; style-src 'unsafe-inline'; font-src data:; media-src https:; script-src 'none'; connect-src 'none'; form-action 'none'"
    }

    func resource(at path: String) async throws -> NovelResource {
        guard path.hasPrefix("chapter/"), path.hasSuffix(".html"),
              let index = Int(path.dropFirst("chapter/".count).dropLast(".html".count)),
              chapters.indices.contains(index) else { throw URLError(.fileDoesNotExist) }
        if let cached = cached(index) { return NovelResource(data: cached, mimeType: "text/html") }
        let chapter = chapters[index]
        let html: String
        do {
            let body = try await NovelPluginRuntime.shared.chapter(pluginID, path: chapter.path)
            html = NovelPluginChapterPage.html(title: chapter.name, body: body)
            store(index, Data(html.utf8))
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

    private func cached(_ index: Int) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return cache[index]
    }

    private func store(_ index: Int, _ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        cache[index] = data
        order.removeAll { $0 == index }
        order.append(index)
        while order.count > 6 { cache[order.removeFirst()] = nil }
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
