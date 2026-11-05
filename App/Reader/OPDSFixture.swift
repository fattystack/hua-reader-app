#if DEBUG
import Foundation
import SwiftData
import UIKit

/// `-UITestOPDSFixture`: serves a tiny OPDS catalog for the fake host https://opds.test/ and a fake Komga for
/// https://komga.test/ (which remembers read-progress PATCHes), and adds both as servers. https://kavita.test/ is a
/// fake Kavita (OPDS with page streaming plus the reader API); the UI test adds it through the form.
final class OPDSFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { ["opds.test", "komga.test", "kavita.test"].contains(request.url?.host) }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let (type, body) = switch url.host {
        case "komga.test": Self.komga(url, request)
        case "kavita.test": Self.kavita(url, request)
        default: Self.respond(to: url)
        }
        let response = HTTPURLResponse(
            url: url, statusCode: body == nil ? 404 : 200, httpVersion: nil, headerFields: ["Content-Type": type]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    private static let atom = "application/atom+xml;profile=opds-catalog"
    private static let books = ["One": "Fixture Chapter One", "Two": "Fixture Chapter Two", "Three": "Hidden Chapter Three"]

    private static func respond(to url: URL) -> (String, Data?) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.path {
        case "", "/":
            return (atom, feed("Fixture Library", """
                <link rel="search" href="/opensearch.xml" type="application/opensearchdescription+xml"/>
                <entry><title>All Comics</title><id>all</id>
                <link rel="subsection" href="/all.xml" type="\(atom)"/></entry>
                """))
        case "/all.xml":
            let page2 = query.contains { $0.name == "page" }
            return (atom, feed("All Comics", """
                <link rel="search" href="/opensearch.xml" type="application/opensearchdescription+xml"/>
                \(page2 ? "" : #"<link rel="next" href="/all.xml?page=2" type="\#(atom)"/>"#)
                \(page2 ? entry("Three") : entry("One") + entry("Two"))
                """))
        case "/opensearch.xml":
            return ("application/opensearchdescription+xml", Data("""
                <OpenSearchDescription><Url type="application/atom+xml" template="https://opds.test/search?q={searchTerms}"/></OpenSearchDescription>
                """.utf8))
        case "/search":
            let term = query.first { $0.name == "q" }?.value?.lowercased() ?? ""
            let hits = books.filter { $0.value.lowercased().contains(term) }.keys.sorted().map(entry).joined()
            return (atom, feed("Results", hits))
        case "/dl/One.cbz", "/dl/Two.cbz", "/dl/Three.cbz":
            return ("application/vnd.comicbook+zip", cbz())
        case "/t/One.jpg", "/t/Two.jpg", "/t/Three.jpg":
            return ("image/jpeg", page(["One.jpg", "Two.jpg", "Three.jpg"].firstIndex(of: url.lastPathComponent) ?? 0))
        default:
            return ("text/plain", nil)
        }
    }

    // MARK: Komga

    private static let komgaLock = NSLock()
    nonisolated(unsafe) static var komgaProgress: [String: (page: Int, completed: Bool)] = ["v2": (2, false), "v3": (3, true)]
    private static let komgaBooks: [String: [(id: String, title: String)]] = [
        "s1": [("v1", "Fixture Volume 1"), ("v2", "Fixture Volume 2")],
        "s2": [("v3", "Other Volume 1")],
    ]

    // s3 shares a genre and the author with s1, s4 shares nothing, s2 has no metadata.
    private static let komgaSeries: [(name: String, books: Int, id: String)] = [
        ("Fixture Series", 2, "s1"), ("Another Series", 1, "s2"),
        ("Companion Series", 1, "s3"), ("Sports Series", 1, "s4"),
    ]

    private static func komgaSeriesJSON(_ series: (name: String, books: Int, id: String)) -> String {
        let extras = switch series.id {
        case "s1": #","metadata":{"status":"ONGOING","genres":["Fantasy","Mystery","Drama","Seinen"],"summary":"A made-up Komga series. Its hero finds a broken sword and every swing makes him stronger. Kings and guilds start to notice the blacksmith who never sleeps. Each volume raises the stakes a little more.","alternateTitles":[{"label":"Korean","title":"템빨"},{"label":"English","title":"Overgeared"},{"label":"Japanese","title":"テムパル"}]},"booksMetadata":{"authors":[{"name":"Mika Sato","role":"writer"}]}"#
        case "s3": #","metadata":{"genres":["Fantasy"]},"booksMetadata":{"authors":[{"name":"Mika Sato","role":"writer"}]}"#
        case "s4": #","metadata":{"genres":["Sports"]}"#
        default: ""
        }
        return #"{"id":"\#(series.id)","name":"\#(series.name)","booksCount":\#(series.books)\#(extras)}"#
    }

    private static func komga(_ url: URL, _ request: URLRequest) -> (String, Data?) {
        let json = "application/json"
        let parts = url.path.split(separator: "/").map(String.init).dropFirst(2).map { $0 }
        func page(_ items: [String]) -> Data { Data(#"{"content":[\#(items.joined(separator: ","))],"last":true}"#.utf8) }
        guard url.path.hasPrefix("/api/v1/"), let kind = parts.first, let last = parts.last else { return ("text/plain", nil) }
        let id = parts.count > 1 ? parts[1] : ""
        if last == "latest", kind == "books" {
            return (json, page(["s1": komgaBooks["s1"]!, "s2": komgaBooks["s2"]!].sorted { $0.key < $1.key }.flatMap { series in
                series.value.map { #"{"id":"\#($0.id)","name":"\#($0.title)","seriesId":"\#(series.key)","seriesTitle":"Series \#(series.key)","media":{"pagesCount":3}}"# }
            }))
        } else if last == "libraries" {
            return (json, Data(#"[{"id":"l1","name":"Fixture Manga"}]"#.utf8))
        } else if kind == "series", parts.count == 1 || last == "latest" {
            let term = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "search" }?.value?.lowercased()
            return (json, page(komgaSeries.filter { term == nil || $0.name.lowercased().contains(term!) }.map(komgaSeriesJSON)))
        } else if kind == "series", parts.count == 2, let series = komgaSeries.first(where: { $0.id == id }) {
            return (json, Data(komgaSeriesJSON(series).utf8))
        } else if kind == "series", last == "books" {
            komgaLock.lock()
            defer { komgaLock.unlock() }
            return (json, page((komgaBooks[id] ?? []).map { book in
                let progress = komgaProgress[book.id].map { #","readProgress":{"page":\#($0.page),"completed":\#($0.completed)}"# } ?? ""
                return #"{"id":"\#(book.id)","name":"\#(book.title)","media":{"pagesCount":3}\#(progress)}"#
            }))
        } else if kind == "books", last == "file" {
            return ("application/vnd.comicbook+zip", cbz())
        } else if last == "thumbnail" {
            return ("image/jpeg", Self.page(["s2": 2, "s3": 1, "s4": 2][id] ?? 0))
        } else if kind == "books", parts.count == 4, parts[2] == "pages" {
            return ("image/jpeg", Self.page((Int(last) ?? 1) - 1))
        } else if last == "read-progress", request.httpMethod == "PATCH" {
            if let dict = try? JSONSerialization.jsonObject(with: bodyData(request)) as? [String: Any],
               let number = dict["page"] as? Int, let done = dict["completed"] as? Bool {
                komgaLock.lock()
                komgaProgress[id] = (number, done)
                komgaLock.unlock()
            }
            return (json, Data())
        }
        return ("text/plain", nil)
    }

    private static func bodyData(_ request: URLRequest) -> Data {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                body += buffer[..<read]
            }
            stream.close()
        }
        return body
    }

    // MARK: Kavita

    /// 0-based page the fake server last saw for its one chapter; starts on the second page.
    nonisolated(unsafe) static var kavitaPage = 1
    private static let kavitaKey = "fixturekey"

    private static func kavita(_ url: URL, _ request: URLRequest) -> (String, Data?) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        let json = "application/json"
        let root = "/api/opds/\(kavitaKey)"
        switch url.path {
        case root:
            return (atom, feed("Fixture Kavita", """
                <entry><title>Fixture Series</title><id>s</id>
                <link rel="subsection" href="\(root)/series/2" type="\(atom)"/></entry>
                """))
        case root + "/series/2":
            return (atom, feed("Fixture Series", """
                <entry><title>Fixture Chapter</title><id>c</id><author><name>Fixture Author</name></author>
                <summary>A generated Kavita chapter with three pages.</summary>
                <link rel="http://opds-spec.org/image/thumbnail" href="/t/One.jpg" type="image/jpeg"/>
                <link rel="http://vaemendis.net/opds-pse/stream" pse:count="3" type="image/jpeg"
                 href="\(root)/image?libraryId=1&amp;seriesId=2&amp;volumeId=3&amp;chapterId=4&amp;pageNumber={pageNumber}&amp;apiKey=\(kavitaKey)"/>
                </entry>
                """))
        case root + "/image":
            return value("apiKey") == kavitaKey ? ("image/jpeg", page(Int(value("pageNumber") ?? "") ?? 0)) : ("text/plain", nil)
        case "/t/One.jpg":
            return respond(to: url)
        case "/api/Plugin/authenticate":
            return value("apiKey") == kavitaKey && request.httpMethod == "POST"
                ? (json, Data(#"{"token":"fixture-jwt"}"#.utf8)) : ("text/plain", nil)
        case "/api/reader/get-progress" where request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-jwt":
            return (json, Data(#"{"pageNum":\#(kavitaPage),"chapterId":4}"#.utf8))
        case "/api/reader/progress" where request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-jwt":
            if let dict = try? JSONSerialization.jsonObject(with: bodyData(request)) as? [String: Any],
               dict["chapterId"] as? Int == 4, dict["seriesId"] as? Int == 2, let number = dict["pageNum"] as? Int {
                komgaLock.lock()
                // A save that repeats the stored page is a needless push; reset so the UI test notices.
                kavitaPage = number == kavitaPage ? 0 : number
                komgaLock.unlock()
            }
            return (json, Data())
        default:
            return ("text/plain", nil)
        }
    }

    private static func feed(_ title: String, _ inner: String) -> Data {
        Data(#"<?xml version="1.0"?><feed xmlns="http://www.w3.org/2005/Atom" xmlns:pse="http://vaemendis.net/opds-pse/ns"><title>\#(title)</title>\#(inner)</feed>"#.utf8)
    }

    private static func entry(_ key: String) -> String {
        """
        <entry><title>\(books[key] ?? key)</title><id>\(key)</id><author><name>Fixture Author</name></author>
        <summary>\(key == "Two" ? "Rank: #12 • Rating: 8.5\n\nA hero rises." : "A generated test comic with three pages.")</summary>
        <link rel="http://opds-spec.org/image/thumbnail" href="/t/\(key).jpg" type="image/jpeg"/>
        <link rel="http://opds-spec.org/acquisition" href="/dl/\(key).cbz" type="application/vnd.comicbook+zip"/></entry>
        """
    }

    private static func page(_ index: Int) -> Data {
        let size = CGSize(width: 400, height: 600)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor(hue: CGFloat(index) / 3, saturation: 0.5, brightness: 0.9, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return image.jpegData(compressionQuality: 0.7) ?? Data()
    }

    private static func cbz() -> Data {
        storedZip((0..<3).map { (String(format: "%03d.jpg", $0), page($0)) })
    }

    /// A minimal ZIP with uncompressed entries.
    private static func storedZip(_ files: [(String, Data)]) -> Data {
        func le<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var out = Data()
        var central = Data()
        for (name, data) in files {
            let crc = crc32(data)
            let offset = UInt32(out.count)
            let nameData = Data(name.utf8)
            var header = le(UInt32(0x04034b50)) + le(UInt16(20)) + le(UInt16(0)) + le(UInt16(0)) + le(UInt32(0))
            header += le(crc) + le(UInt32(data.count)) + le(UInt32(data.count)) + le(UInt16(nameData.count)) + le(UInt16(0))
            out += header + nameData + data
            var entry = le(UInt32(0x02014b50)) + le(UInt16(20)) + le(UInt16(20)) + le(UInt16(0)) + le(UInt16(0)) + le(UInt32(0))
            entry += le(crc) + le(UInt32(data.count)) + le(UInt32(data.count)) + le(UInt16(nameData.count))
            entry += le(UInt16(0)) + le(UInt16(0)) + le(UInt16(0)) + le(UInt16(0)) + le(UInt32(0)) + le(offset)
            central += entry + nameData
        }
        var end = le(UInt32(0x06054b50)) + le(UInt16(0)) + le(UInt16(0)) + le(UInt16(files.count)) + le(UInt16(files.count))
        end += le(UInt32(central.count)) + le(UInt32(out.count)) + le(UInt16(0))
        return out + central + end
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }
}

enum OPDSFixture {
    @MainActor
    static func applyIfRequested(to container: ModelContainer) {
        guard ProcessInfo.processInfo.arguments.contains("-UITestOPDSFixture") else { return }
        OPDSFixtureProtocol.komgaProgress = ["v2": (2, false), "v3": (3, true)]
        OPDSFixtureProtocol.kavitaPage = 1
        URLProtocol.registerClass(OPDSFixtureProtocol.self)
        let context = container.mainContext
        try? context.delete(model: ServerRecord.self)
        context.insert(ServerRecord(name: "Fixture Library", urlString: "https://opds.test/", username: ""))
        let komga = ServerRecord(name: "Fixture Komga", urlString: "https://komga.test/", username: "", kind: .komga)
        context.insert(komga)
        // `-UITestNewChapters`: Fixture Series in the Library as a refresh would leave it, one chapter past its baseline.
        if ProcessInfo.processInfo.arguments.contains("-UITestNewChapters") {
            let series = SavedSeries(serverID: komga.id, seriesID: "s1", title: "Fixture Series", thumbnailURL: nil)
            series.inLibrary = true
            series.chapterCount = 2
            series.newChaptersBaseline = 1
            context.insert(series)
        }
        try? context.save()
    }
}
#endif
