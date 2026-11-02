import Foundation

/// One acquisition link (a downloadable file) of an OPDS entry.
public struct OPDSAcquisition: Hashable, Sendable {
    public var url: URL
    public var mimeType: String

    public init(url: URL, mimeType: String) {
        self.url = url
        self.mimeType = mimeType
    }

    /// What the importer can open, from the link's mime type or, failing that, the URL's extension.
    public var kind: ImportFileKind {
        switch mimeType.lowercased().split(separator: ";").first.map(String.init) ?? "" {
        case "application/zip", "application/x-cbz", "application/vnd.comicbook+zip":
            return .archive
        case "image/jpeg", "image/png", "image/webp", "image/gif":
            return .image
        case "application/pdf":
            return .pdf
        case "application/epub+zip":
            return .epub
        case "application/x-cbr", "application/vnd.comicbook-rar", "application/x-rar-compressed":
            return .unsupported("CBR/RAR isn't supported yet.")
        default:
            return PageList.kind(forFileName: url.lastPathComponent, epub: true)
        }
    }

    /// File extension to give the downloaded file so the importer recognizes it.
    public var fileExtension: String {
        switch kind {
        case .archive: "cbz"
        case .pdf: "pdf"
        case .epub: PageList.epubExtension
        case .image: mimeType.contains("png") ? "png" : mimeType.contains("webp") ? "webp" : mimeType.contains("gif") ? "gif" : "jpg"
        case .unsupported: PageList.fileExtension(url.lastPathComponent)
        }
    }
}

/// An OPDS-PSE page-streaming link: `url` is the first page, `count` the number of pages.
public struct OPDSStream: Hashable, Sendable {
    public var url: URL
    public var count: Int

    /// Most pages a streamed book may have. No real book comes near it; a server's count above it is not believed, since
    /// the reader lists every page up front and an absurd count would hang the app.
    public static let maxPages = 50_000

    public init(url: URL, count: Int) {
        self.url = url
        self.count = count
    }

    /// The image URL of a 0-based page.
    public func page(_ index: Int) -> URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "pageNumber" }
        items.append(URLQueryItem(name: "pageNumber", value: "\(index)"))
        components.queryItems = items
        return components.url!
    }
}

public struct OPDSEntry: Hashable, Sendable {
    public var id: String
    public var title: String
    public var author: String?
    public var summary: String?
    public var thumbnail: URL?
    /// Sub-catalog to open, for navigation entries.
    public var navigation: URL?
    public var acquisitions: [OPDSAcquisition]
    public var stream: OPDSStream?

    public init(
        id: String, title: String, author: String? = nil, summary: String? = nil,
        thumbnail: URL? = nil, navigation: URL? = nil, acquisitions: [OPDSAcquisition] = []
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.summary = summary
        self.thumbnail = thumbnail
        self.navigation = navigation
        self.acquisitions = acquisitions
    }
}

public enum OPDSSearch: Hashable, Sendable {
    /// URL template with `{searchTerms}` (OpenSearch) or `{?query}` (OPDS 2); `base` resolves a relative result.
    case template(String, base: URL)
    /// OpenSearch description document; fetch it and pass the data to `OPDSParser.openSearchTemplate`.
    case description(URL)

    public func url(for term: String) -> URL? {
        guard case .template(let template, let base) = self else { return nil }
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#?/:;"))
        let encoded = term.addingPercentEncoding(withAllowedCharacters: allowed) ?? term
        var text = template
        if let range = text.range(of: #"\{\?([A-Za-z]+)[^}]*\}"#, options: .regularExpression) {
            let name = text[range].dropFirst(2).prefix { $0.isLetter }
            let separator = text[..<range.lowerBound].contains("?") ? "&" : "?"
            text.replaceSubrange(range, with: "\(separator)\(name)=\(encoded)")
        }
        text = text.replacingOccurrences(of: "{searchTerms}", with: encoded)
        // Optional OpenSearch parameters such as {startPage?} are dropped.
        text = text.replacingOccurrences(of: #"\{[^}]*\?\}"#, with: "", options: .regularExpression)
        return URL(string: text, relativeTo: base)?.absoluteURL
    }
}

public struct OPDSFeed: Equatable, Sendable {
    public var title: String
    public var entries: [OPDSEntry]
    public var next: URL?
    public var search: OPDSSearch?
}

public enum OPDSError: LocalizedError, Equatable {
    case notOPDS

    public var errorDescription: String? {
        "This address didn't return an OPDS catalog."
    }
}

public enum OPDSParser {
    /// Parses an OPDS 1.2 Atom or OPDS 2.0 JSON feed. Relative links are resolved against `url`.
    public static func parse(_ data: Data, url: URL) throws -> OPDSFeed {
        let first = data.first { !" \n\r\t".utf8.contains($0) }
        if first == UInt8(ascii: "{") { return try parseJSON(data, url: url) }
        return try AtomParser(base: url).parse(data)
    }

    /// The Atom result template of an OpenSearch description document.
    public static func openSearchTemplate(_ data: Data) -> String? {
        let parser = OpenSearchParser()
        let xml = XMLParser(data: data)
        xml.delegate = parser
        xml.parse()
        return parser.template
    }

    static func resolve(_ href: String?, _ base: URL) -> URL? {
        guard let href, !href.isEmpty else { return nil }
        return URL(string: href, relativeTo: base)?.absoluteURL
    }

    // MARK: OPDS 2.0

    private static func parseJSON(_ data: Data, url: URL) throws -> OPDSFeed {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["metadata"] != nil || root["publications"] != nil || root["navigation"] != nil
        else { throw OPDSError.notOPDS }

        let title = (root["metadata"] as? [String: Any])?["title"] as? String ?? ""
        var feed = OPDSFeed(title: title, entries: [])
        for link in root["links"] as? [[String: Any]] ?? [] {
            let rels = relations(link["rel"])
            let href = link["href"] as? String
            if rels.contains("next") { feed.next = resolve(href, url) }
            if rels.contains("search"), let href {
                feed.search = link["templated"] as? Bool == true
                    ? .template(href, base: url)
                    : resolve(href, url).map(OPDSSearch.description)
            }
        }

        func add(_ node: [String: Any]) {
            for link in node["navigation"] as? [[String: Any]] ?? [] {
                guard let target = resolve(link["href"] as? String, url) else { continue }
                feed.entries.append(OPDSEntry(
                    id: target.absoluteString, title: link["title"] as? String ?? target.absoluteString,
                    navigation: target
                ))
            }
            for pub in node["publications"] as? [[String: Any]] ?? [] {
                feed.entries.append(publication(pub, url))
            }
        }
        add(root)
        for group in root["groups"] as? [[String: Any]] ?? [] {
            add(group)
        }
        return feed
    }

    private static func relations(_ rel: Any?) -> [String] {
        if let text = rel as? String { return [text] }
        return rel as? [String] ?? []
    }

    private static func publication(_ pub: [String: Any], _ url: URL) -> OPDSEntry {
        let meta = pub["metadata"] as? [String: Any] ?? [:]
        let title = meta["title"] as? String ?? "Untitled"
        var entry = OPDSEntry(
            id: meta["identifier"] as? String ?? title,
            title: title,
            summary: meta["description"] as? String
        )
        entry.author = names(meta["author"]).joined(separator: ", ").nilIfEmpty
        entry.thumbnail = ((pub["images"] as? [[String: Any]])?.first).flatMap { resolve($0["href"] as? String, url) }
        for link in pub["links"] as? [[String: Any]] ?? [] {
            guard let target = resolve(link["href"] as? String, url) else { continue }
            let rels = relations(link["rel"])
            if rels.contains(where: { $0.hasPrefix("http://opds-spec.org/acquisition") }) {
                entry.acquisitions.append(OPDSAcquisition(url: target, mimeType: link["type"] as? String ?? ""))
            } else if entry.thumbnail == nil, rels.contains(where: { $0.contains("image") || $0.contains("thumbnail") }) {
                entry.thumbnail = target
            }
        }
        return entry
    }

    private static func names(_ value: Any?) -> [String] {
        if let text = value as? String { return [text] }
        if let object = value as? [String: Any] { return (object["name"] as? String).map { [$0] } ?? [] }
        return (value as? [Any])?.flatMap(names) ?? []
    }

    // MARK: OPDS 1.2

    private final class AtomParser: NSObject, XMLParserDelegate {
        let base: URL
        var feed = OPDSFeed(title: "", entries: [])
        var sawFeed = false
        var entry: OPDSEntry?
        var path: [String] = []
        var text = ""

        init(base: URL) { self.base = base }

        func parse(_ data: Data) throws -> OPDSFeed {
            let xml = XMLParser(data: data)
            xml.delegate = self
            guard xml.parse(), sawFeed else { throw OPDSError.notOPDS }
            return feed
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            if path.isEmpty {
                guard name == "feed" else { parser.abortParsing(); return }
                sawFeed = true
            }
            path.append(name)
            text = ""
            if name == "entry", path.count == 2 { entry = OPDSEntry(id: "", title: "") }
            if name == "link" { link(attributes) }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let parent = path.dropLast().last
            path.removeLast()
            switch (name, parent) {
            case ("title", "feed"): feed.title = value
            case ("title", "entry"): entry?.title = value
            case ("id", "entry"): entry?.id = value
            case ("name", "author") where entry != nil:
                let names = [entry?.author, value].compactMap { $0?.nilIfEmpty }
                entry?.author = names.joined(separator: ", ")
            case ("summary", "entry"), ("content", "entry"):
                if entry?.summary == nil || name == "summary" { entry?.summary = value.nilIfEmpty }
            case ("entry", "feed"):
                if var done = entry {
                    if done.id.isEmpty { done.id = done.navigation?.absoluteString ?? done.title }
                    feed.entries.append(done)
                }
                entry = nil
            default: break
            }
            text = ""
        }

        func link(_ attributes: [String: String]) {
            let rel = attributes["rel"] ?? ""
            let type = attributes["type"] ?? ""
            guard let target = OPDSParser.resolve(attributes["href"], base) ?? OPDSParser.resolve(
                attributes["href"]?.replacingOccurrences(of: "{pageNumber}", with: "0"), base) else { return }
            if entry == nil {
                if rel == "next" { feed.next = target }
                if rel == "search" {
                    if type.contains("opensearchdescription") {
                        feed.search = .description(target)
                    } else if let href = attributes["href"] {
                        feed.search = .template(href, base: base)
                    }
                }
                return
            }
            if rel == "http://vaemendis.net/opds-pse/stream" {
                // The href holds a {pageNumber} placeholder, which is not a valid URL until filled in.
                let href = (attributes["href"] ?? "").replacingOccurrences(of: "{pageNumber}", with: "0")
                if let first = OPDSParser.resolve(href, base), let count = attributes["pse:count"].flatMap(Int.init),
                   count > 0, count <= OPDSStream.maxPages {
                    entry?.stream = OPDSStream(url: first, count: count)
                }
            } else if rel.hasPrefix("http://opds-spec.org/acquisition") {
                entry?.acquisitions.append(OPDSAcquisition(url: target, mimeType: type))
            } else if rel == "http://opds-spec.org/image/thumbnail" {
                entry?.thumbnail = target
            } else if rel == "http://opds-spec.org/image", entry?.thumbnail == nil {
                entry?.thumbnail = target
            } else if type.contains("atom+xml"), !["self", "up"].contains(rel) {
                entry?.navigation = target
            }
        }
    }

    private final class OpenSearchParser: NSObject, XMLParserDelegate {
        var template: String?

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            guard name == "Url", template == nil, let found = attributes["template"],
                  (attributes["type"] ?? "").contains("atom+xml") || (attributes["type"] ?? "").isEmpty
            else { return }
            template = found
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
