import Foundation
import ZIPFoundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// One file inside an EPUB, as the package document lists it.
public struct EPUBResource: Equatable, Sendable {
    public var id: String
    /// Zip entry path, percent-decoded, relative to the archive root.
    public var path: String
    public var mediaType: String
    /// Space-separated `properties` on the manifest item ("nav", "cover-image").
    public var properties: Set<String>

    public init(id: String, path: String, mediaType: String, properties: Set<String> = []) {
        self.id = id
        self.path = path
        self.mediaType = mediaType
        self.properties = properties
    }

    public var isDocument: Bool {
        let type = mediaType.lowercased()
        return type == "application/xhtml+xml" || type == "text/html" || type == "application/xml"
    }

    public var isImage: Bool { mediaType.lowercased().hasPrefix("image/") }
}

/// The package document (OPF): metadata, the files, and the reading order.
public struct EPUBPackage: Equatable, Sendable {
    public var title: String
    public var author: String?
    public var language: String?
    public var items: [String: EPUBResource]
    /// Documents in reading order. Items the spine marks `linear="no"` are left out.
    public var spine: [EPUBResource]
    public var coverPath: String?
    public var navPath: String?
    public var ncxPath: String?

    public init(
        title: String, author: String?, language: String?, items: [String: EPUBResource], spine: [EPUBResource],
        coverPath: String?, navPath: String?, ncxPath: String?
    ) {
        self.title = title
        self.author = author
        self.language = language
        self.items = items
        self.spine = spine
        self.coverPath = coverPath
        self.navPath = navPath
        self.ncxPath = ncxPath
    }
}

/// One line of the table of contents, pointing at a document and maybe a fragment inside it.
public struct EPUBTOCEntry: Equatable, Sendable {
    public var title: String
    public var path: String
    public var fragment: String?

    public init(title: String, path: String, fragment: String? = nil) {
        self.title = title
        self.path = path
        self.fragment = fragment
    }
}

public enum EPUBError: Error, Equatable, Sendable {
    case unreadable
    case missingContainer
    case missingPackage(String)
    case noReadableContent
    case missingEntry(String)
    case entryTooLarge(String)
}

extension EPUBError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unreadable: "The file is corrupt or isn't a valid EPUB."
        case .missingContainer: "The EPUB has no META-INF/container.xml."
        case .missingPackage(let path): "The EPUB's package document \(path) is missing or unreadable."
        case .noReadableContent: "The EPUB has no readable chapters."
        case .missingEntry(let path): "Missing EPUB entry \(path)."
        case .entryTooLarge(let path): "\(PageList.fileName(path)) is too large to read."
        }
    }
}

/// EPUB parsing. Paths are the archive's own entry names and are never joined onto a directory on disk.
public enum EPUB {
    /// The OPF path named by `META-INF/container.xml`, or nil when the file names none.
    public static func packagePath(container: Data) -> String? {
        guard let root = XMLNode.parse(container) else { return nil }
        for rootfile in root.descendants(named: "rootfile") {
            guard let path = rootfile.attribute("full-path"), !path.isEmpty else { continue }
            let type = rootfile.attribute("media-type") ?? ""
            if type.isEmpty || type == "application/oebps-package+xml" { return normalize(path) }
        }
        return root.descendants(named: "rootfile").first?.attribute("full-path").map(normalize)
    }

    /// Reads the package document found at `path` (which gives hrefs their base folder).
    public static func package(opf: Data, at path: String) throws -> EPUBPackage {
        guard let root = XMLNode.parse(opf) else { throw EPUBError.missingPackage(path) }
        let base = path
        var items: [String: EPUBResource] = [:]
        var order: [String] = []
        if let manifest = root.descendants(named: "manifest").first {
            for item in manifest.children where item.name == "item" {
                guard let id = item.attribute("id"), let href = item.attribute("href"), !href.isEmpty else { continue }
                let properties = Set((item.attribute("properties") ?? "").split(separator: " ").map(String.init))
                let resource = EPUBResource(
                    id: id, path: resolve(href, relativeTo: base), mediaType: item.attribute("media-type") ?? "",
                    properties: properties
                )
                if items[id] == nil { order.append(id) }
                items[id] = resource
            }
        }
        var spine: [EPUBResource] = []
        var ncxID: String?
        if let spineNode = root.descendants(named: "spine").first {
            ncxID = spineNode.attribute("toc")
            for ref in spineNode.children where ref.name == "itemref" {
                guard let idref = ref.attribute("idref"), let item = items[idref] else { continue }
                if ref.attribute("linear")?.lowercased() == "no" { continue }
                guard item.isDocument else { continue }
                spine.append(item)
            }
        }
        var title = ""
        var author: String?
        var language: String?
        var coverID: String?
        if let metadata = root.descendants(named: "metadata").first {
            for node in metadata.children {
                switch node.name {
                case "title": if title.isEmpty { title = node.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                case "creator": if author == nil { author = nonEmpty(node.text) }
                case "language": if language == nil { language = nonEmpty(node.text) }
                case "meta": if node.attribute("name") == "cover", let content = node.attribute("content") { coverID = content }
                default: break
                }
            }
        }
        let ordered = order.compactMap { items[$0] }
        var cover = ordered.first { $0.properties.contains("cover-image") }
        if cover == nil, let coverID, let item = items[coverID], item.isImage { cover = item }
        if cover == nil, let item = items["cover"], item.isImage { cover = item }
        if cover == nil, let item = items["cover-image"], item.isImage { cover = item }
        let nav = ordered.first { $0.properties.contains("nav") }
        let ncx = ncxID.flatMap { items[$0] } ?? ordered.first { $0.mediaType == "application/x-dtbncx+xml" }
        return EPUBPackage(
            title: title, author: author, language: language, items: items, spine: spine,
            coverPath: cover?.path, navPath: nav?.path, ncxPath: ncx?.path
        )
    }

    /// The EPUB 3 navigation document: every link under `<nav epub:type="toc">`, or the first `<nav>`, in order.
    public static func toc(nav: Data, at path: String) -> [EPUBTOCEntry] {
        guard let root = XMLNode.parse(nav) else { return [] }
        let navs = root.descendants(named: "nav")
        let chosen = navs.first { ($0.attribute("type") ?? "").split(separator: " ").contains("toc") } ?? navs.first
        guard let chosen else { return [] }
        return chosen.descendants(named: "a").compactMap { link in
            guard let href = link.attribute("href") else { return nil }
            let title = link.allText.trimmingCharacters(in: .whitespacesAndNewlines)
            return entry(href: href, title: title, base: path)
        }
    }

    /// The EPUB 2 NCX: every `navPoint`, in document order.
    public static func toc(ncx: Data, at path: String) -> [EPUBTOCEntry] {
        guard let root = XMLNode.parse(ncx) else { return [] }
        return root.descendants(named: "navPoint").compactMap { point in
            guard let content = point.children.first(where: { $0.name == "content" }),
                  let src = content.attribute("src") else { return nil }
            let label = point.children.first { $0.name == "navLabel" }
            let title = (label?.descendants(named: "text").first?.allText ?? label?.allText ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return entry(href: src, title: title, base: path)
        }
    }

    /// The spine as chapters, each titled by the first table-of-contents line that points into it.
    public static func chapters(_ package: EPUBPackage, toc: [EPUBTOCEntry]) -> [NovelChapter] {
        var titles: [String: String] = [:]
        for entry in toc where !entry.title.isEmpty && titles[entry.path] == nil {
            titles[entry.path] = entry.title
        }
        return package.spine.map { NovelChapter(path: $0.path, title: titles[$0.path]) }
    }

    /// Characters of readable text in an XHTML document: everything outside tags from `<body>` on.
    /// A rough count for the time-left estimate, not a renderer.
    public static func textLength(xhtml: Data) -> Int {
        let text = String(decoding: xhtml, as: UTF8.self)
        let body = text.range(of: "<body", options: .caseInsensitive).map { text[$0.lowerBound...] } ?? text[...]
        var count = 0
        var inTag = false
        var lastWasSpace = true
        for character in body {
            if character == "<" { inTag = true; continue }
            if character == ">" { inTag = false; continue }
            if inTag { continue }
            if character.isWhitespace || character.isNewline {
                if !lastWasSpace { count += 1 }
                lastWasSpace = true
            } else {
                count += 1
                lastWasSpace = false
            }
        }
        return count
    }

    /// Resolves an href against the folder of `base` (an entry path), dropping any fragment and percent-encoding.
    public static func resolve(_ href: String, relativeTo base: String) -> String {
        let withoutFragment = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let withoutQuery = withoutFragment.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let decoded = withoutQuery.removingPercentEncoding ?? withoutQuery
        if decoded.hasPrefix("/") { return normalize(String(decoded.dropFirst())) }
        var folder = base.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        folder.removeLast()
        return normalize((folder + [decoded]).joined(separator: "/"))
    }

    /// The fragment of an href, or nil when it has none.
    public static func fragment(of href: String) -> String? {
        guard let hash = href.firstIndex(of: "#") else { return nil }
        let value = String(href[href.index(after: hash)...])
        return value.isEmpty ? nil : value
    }

    /// Collapses `.` and `..` and repeated slashes. A path that climbs above the root stops at the root.
    public static func normalize(_ path: String) -> String {
        var parts: [String] = []
        for part in path.replacingOccurrences(of: "\\", with: "/").split(separator: "/", omittingEmptySubsequences: true) {
            switch part {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(String(part))
            }
        }
        return parts.joined(separator: "/")
    }

    /// The content type to serve an entry as.
    public static func mimeType(forPath path: String) -> String {
        switch PageList.fileExtension(path) {
        case "xhtml", "xht": "application/xhtml+xml"
        case "html", "htm": "text/html"
        case "css": "text/css"
        case "js": "text/javascript"
        case "xml", "opf": "application/xml"
        case "ncx": "application/x-dtbncx+xml"
        case "svg": "image/svg+xml"
        case "jpg", "jpeg": "image/jpeg"
        case "png": "image/png"
        case "gif": "image/gif"
        case "webp": "image/webp"
        case "avif": "image/avif"
        case "ttf": "font/ttf"
        case "otf": "font/otf"
        case "woff": "font/woff"
        case "woff2": "font/woff2"
        case "mp3": "audio/mpeg"
        case "mp4", "m4v": "video/mp4"
        case "txt": "text/plain"
        default: "application/octet-stream"
        }
    }

    public static func isText(mimeType: String) -> Bool {
        mimeType.hasPrefix("text/") || mimeType.hasSuffix("xml") || mimeType == "text/javascript"
    }

    private static func entry(href: String, title: String, base: String) -> EPUBTOCEntry? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), !trimmed.contains("://") else { return nil }
        return EPUBTOCEntry(title: title, path: resolve(trimmed, relativeTo: base), fragment: fragment(of: trimmed))
    }

    private static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// A novel's package and chapters, as `EPUBArchive.book()` reads them. The chapters follow the spine; a document
/// the table of contents names but the spine skips is not one of them.
public struct EPUBBook: Equatable, Sendable {
    public var package: EPUBPackage
    public var chapters: [NovelChapter]

    public init(package: EPUBPackage, chapters: [NovelChapter]) {
        self.package = package
        self.chapters = chapters
    }
}

/// An open EPUB. Reads are serialised, so one archive can serve a reader from any thread.
/// Entry names are looked up as given; nothing from the archive is ever used as a path on disk.
public final class EPUBArchive: @unchecked Sendable {
    /// Declared size of any one entry a reader will load. 64 MiB.
    public static let maxEntryBytes: UInt64 = 64 * 1024 * 1024
    /// Documents counted for the time-left estimate at import. 8 MiB each; larger ones count as empty.
    public static let maxCountedDocumentBytes: UInt64 = 8 * 1024 * 1024

    private let archive: Archive
    /// Entries by path, read once; the central directory is not scanned again for every resource a page requests.
    private let entries: [String: Entry]
    private let lock = NSLock()
    public let url: URL

    public init(url: URL) throws {
        self.url = url
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw EPUBError.unreadable
        }
        var byPath: [String: Entry] = [:]
        for entry in archive where byPath[entry.path] == nil { byPath[entry.path] = entry }
        entries = byPath
    }

    public func contains(_ path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return entry(for: path) != nil
    }

    /// The bytes of one entry. Throws when the entry is missing, is not a file, or is larger than `limit`.
    public func data(at path: String, limit: UInt64 = EPUBArchive.maxEntryBytes) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entry(for: path), entry.type == .file else { throw EPUBError.missingEntry(path) }
        guard UInt64(entry.uncompressedSize) <= limit else { throw EPUBError.entryTooLarge(path) }
        var data = Data()
        data.reserveCapacity(Int(entry.uncompressedSize))
        var exceeded = false
        do {
            _ = try archive.extract(entry) { chunk in
                guard !exceeded else { return }
                if UInt64(data.count + chunk.count) > limit { exceeded = true; return }
                data.append(chunk)
            }
        } catch {
            throw EPUBError.missingEntry(path)
        }
        if exceeded { throw EPUBError.entryTooLarge(path) }
        return data
    }

    /// Reads the container, the package, and the table of contents. Counts each chapter's text.
    public func book() throws -> EPUBBook {
        let container: Data
        do {
            container = try data(at: "META-INF/container.xml")
        } catch {
            throw EPUBError.missingContainer
        }
        guard let packagePath = EPUB.packagePath(container: container) else { throw EPUBError.missingContainer }
        let opf: Data
        do {
            opf = try data(at: packagePath)
        } catch {
            throw EPUBError.missingPackage(packagePath)
        }
        let package = try EPUB.package(opf: opf, at: packagePath)
        guard !package.spine.isEmpty else { throw EPUBError.noReadableContent }
        var toc: [EPUBTOCEntry] = []
        if let navPath = package.navPath, let nav = try? data(at: navPath) {
            toc = EPUB.toc(nav: nav, at: navPath)
        }
        if toc.isEmpty, let ncxPath = package.ncxPath, let ncx = try? data(at: ncxPath) {
            toc = EPUB.toc(ncx: ncx, at: ncxPath)
        }
        var chapters = EPUB.chapters(package, toc: toc)
        for index in chapters.indices {
            guard let document = try? data(at: chapters[index].path, limit: Self.maxCountedDocumentBytes) else { continue }
            chapters[index].characters = EPUB.textLength(xhtml: document)
        }
        return EPUBBook(package: package, chapters: chapters)
    }

    /// Entry names can differ from an href by percent-encoding or a leading "./"; try the plain name, then the encoded one.
    private func entry(for path: String) -> Entry? {
        let normalized = EPUB.normalize(path)
        if let entry = entries[normalized] { return entry }
        if let decoded = normalized.removingPercentEncoding, decoded != normalized, let entry = entries[decoded] { return entry }
        let allowed = CharacterSet.urlPathAllowed
        if let encoded = normalized.addingPercentEncoding(withAllowedCharacters: allowed), encoded != normalized,
           let entry = entries[encoded] { return entry }
        return nil
    }
}

/// Writes an EPUB: a zip whose first entry is the stored `mimetype`. Used by fixtures and the debug seed.
public enum EPUBWriter {
    public static let mimetype = "application/epub+zip"

    /// `entries` are (path, bytes); the `mimetype` entry is added first and stored, as the format requires.
    public static func write(entries: [(path: String, data: Data)], to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        let archive = try Archive(url: url, accessMode: .create)
        let all = [(path: "mimetype", data: Data(mimetype.utf8))] + entries.filter { $0.path != "mimetype" }
        for entry in all {
            let data = entry.data
            try archive.addEntry(
                with: entry.path, type: .file, uncompressedSize: Int64(data.count),
                compressionMethod: entry.path == "mimetype" ? .none : .deflate
            ) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
    }

    /// A three-chapter sample novel, for tests and the UI-test library.
    public static func writeSample(to url: URL, title: String = "Sample Novel", author: String = "Reader") throws {
        func page(_ heading: String, _ paragraphs: [String]) -> Data {
            let body = paragraphs.map { "<p>\($0)</p>" }.joined()
            return Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?><html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>\(heading)</title></head><body><h1>\(heading)</h1>\(body)</body></html>".utf8)
        }
        let filler = Array(repeating: "The tide came in slowly over the ashen sand, and the lamps along the harbour wall flickered one by one as the evening settled.", count: 24)
        let opf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="uid">urn:uuid:reader-sample</dc:identifier>
            <dc:title>\(title)</dc:title>
            <dc:creator>\(author)</dc:creator>
            <dc:language>en</dc:language>
          </metadata>
          <manifest>
            <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            <item id="c1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
            <item id="c2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>
            <item id="c3" href="text/ch3.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine><itemref idref="c1"/><itemref idref="c2"/><itemref idref="c3"/></spine>
        </package>
        """
        let nav = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head>
        <body><nav epub:type="toc"><ol>
          <li><a href="text/ch1.xhtml">Chapter 1: The Harbour</a></li>
          <li><a href="text/ch2.xhtml">Chapter 2: The Long Road</a></li>
          <li><a href="text/ch3.xhtml">Chapter 3: Ashfall</a></li>
        </ol></nav></body></html>
        """
        try write(entries: [
            ("META-INF/container.xml", Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
              <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
            </container>
            """.utf8)),
            ("OEBPS/content.opf", Data(opf.utf8)),
            ("OEBPS/nav.xhtml", Data(nav.utf8)),
            ("OEBPS/text/ch1.xhtml", page("Chapter 1: The Harbour", filler)),
            ("OEBPS/text/ch2.xhtml", page("Chapter 2: The Long Road", filler)),
            ("OEBPS/text/ch3.xhtml", page("Chapter 3: Ashfall", ["The end."])),
        ], to: url)
    }
}

/// A small element tree, enough for OPF, NCX and navigation documents. Prefixes are dropped from element names.
final class XMLNode {
    let name: String
    let attributes: [String: String]
    private(set) var children: [XMLNode] = []
    private(set) var text = ""
    weak var parent: XMLNode?

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    /// An attribute by local name: "href" also finds "xlink:href", and "type" finds "epub:type".
    func attribute(_ local: String) -> String? {
        if let exact = attributes[local] { return exact }
        return attributes.first { $0.key.hasSuffix(":" + local) }?.value
    }

    /// Every descendant with this local name, in document order.
    func descendants(named name: String) -> [XMLNode] {
        var found: [XMLNode] = []
        for child in children {
            if child.name == name { found.append(child) }
            found += child.descendants(named: name)
        }
        return found
    }

    /// Text of this element and everything inside it.
    var allText: String { text + children.map(\.allText).joined() }

    static func parse(_ data: Data) -> XMLNode? {
        let builder = XMLTreeBuilder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        _ = parser.parse()
        return builder.root
    }

    fileprivate func append(_ child: XMLNode) {
        child.parent = self
        children.append(child)
    }

    fileprivate func appendText(_ string: String) {
        text += string
    }
}

private final class XMLTreeBuilder: NSObject, XMLParserDelegate {
    private(set) var root: XMLNode?
    private var current: XMLNode?
    /// Entities and DTD subsets are not expanded, so a document cannot balloon; a cap on nodes bounds memory anyway.
    private var count = 0
    private let maxNodes = 200_000

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?, attributes attributeDict: [String: String]
    ) {
        count += 1
        if count > maxNodes { parser.abortParsing(); return }
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let node = XMLNode(name: local, attributes: attributeDict)
        if let current {
            current.append(node)
        } else {
            root = node
        }
        current = node
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        current = current?.parent
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        current?.appendText(string)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        current?.appendText(String(decoding: CDATABlock, as: UTF8.self))
    }
}
