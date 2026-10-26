#if DEBUG
import Foundation
import SwiftData
import UIKit

/// `-UITestOPDSFixture`: serves a tiny OPDS catalog for the fake host https://opds.test/ and adds it as a server.
final class OPDSFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "opds.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let (type, body) = Self.respond(to: url)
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

    private static func feed(_ title: String, _ inner: String) -> Data {
        Data(#"<?xml version="1.0"?><feed xmlns="http://www.w3.org/2005/Atom"><title>\#(title)</title>\#(inner)</feed>"#.utf8)
    }

    private static func entry(_ key: String) -> String {
        """
        <entry><title>\(books[key] ?? key)</title><id>\(key)</id><author><name>Fixture Author</name></author>
        <summary>A generated test comic with three pages.</summary>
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
        URLProtocol.registerClass(OPDSFixtureProtocol.self)
        let context = container.mainContext
        try? context.delete(model: ServerRecord.self)
        context.insert(ServerRecord(name: "Fixture Library", urlString: "https://opds.test/", username: ""))
        try? context.save()
    }
}
#endif
