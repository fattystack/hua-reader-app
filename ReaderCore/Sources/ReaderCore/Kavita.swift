import CryptoKit
import Foundation

/// The ids Kavita's reader API wants, read from the query of an OPDS page-streaming link.
public struct KavitaIDs: Hashable, Sendable {
    public var libraryId: Int
    public var seriesId: Int
    public var volumeId: Int
    public var chapterId: Int

    public init(libraryId: Int, seriesId: Int, volumeId: Int, chapterId: Int) {
        self.libraryId = libraryId
        self.seriesId = seriesId
        self.volumeId = volumeId
        self.chapterId = chapterId
    }

    public init?(streamURL url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func id(_ name: String) -> Int? { items.first { $0.name == name }?.value.flatMap(Int.init) }
        guard let library = id("libraryId"), let series = id("seriesId"),
              let volume = id("volumeId"), let chapter = id("chapterId") else { return nil }
        self.init(libraryId: library, seriesId: series, volumeId: volume, chapterId: chapter)
    }
}

/// Builds Kavita URLs below a server address. The API key doubles as the OPDS path secret and the plugin login.
public struct KavitaAPI: Hashable, Sendable {
    public var base: URL

    public init(base: URL) { self.base = base }

    /// Splits a pasted OPDS address (`https://host/api/opds/<apiKey>`) into the server address and the key.
    public static func parse(opdsAddress url: URL) -> (api: KavitaAPI, apiKey: String)? {
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let at = parts.firstIndex(of: "opds"), at > 0, parts[at - 1] == "api", at + 1 < parts.count,
              var root = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        root.path = "/" + parts[..<(at - 1)].joined(separator: "/")
        root.query = nil
        root.fragment = nil
        return root.url.map { (KavitaAPI(base: $0), parts[at + 1]) }
    }

    /// A folder name for a chapter's page cache, unique per server (ids are ints, so never path-unsafe).
    public func cacheKey(chapter: Int) -> String? {
        SHA256.hash(data: Data("\(base.absoluteString)\n\(chapter)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var root = base.absoluteString
        if root.hasSuffix("/") { root.removeLast() }
        var components = URLComponents(string: root + "/api/" + path)!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return components.url!
    }

    public func opds(apiKey: String) -> URL { url("opds/" + apiKey) }
    /// POST; answers `{"token": ...}`, a JWT for the reader endpoints.
    public func authenticate(apiKey: String) -> URL { url("Plugin/authenticate", ["apiKey": apiKey, "pluginName": "Reader"]) }
    /// GET; answers `{"pageNum": ...}`.
    public func progress(chapter: Int) -> URL { url("reader/get-progress", ["chapterId": "\(chapter)"]) }
    /// POST with `progressBody`.
    public var saveProgress: URL { url("reader/progress") }

    /// `index` is the reader's 0-based page. Kavita counts 0-based too, but marks a chapter read only when
    /// `pageNum` reaches the page count, so the last page is sent as `count`.
    public static func progressBody(_ ids: KavitaIDs, index: Int, count: Int) -> Data {
        let body = ["libraryId": ids.libraryId, "seriesId": ids.seriesId, "volumeId": ids.volumeId,
                    "chapterId": ids.chapterId, "pageNum": index + 1 >= count ? count : index]
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
    }

    public static func token(from data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["token"] as? String
    }

    public static func pageNum(from data: Data) -> Int? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["pageNum"] as? Int
    }
}
