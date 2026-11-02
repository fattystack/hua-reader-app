import XCTest
@testable import ReaderCore

final class KavitaTests: XCTestCase {
    func testParseOPDSAddress() throws {
        let found = try XCTUnwrap(KavitaAPI.parse(opdsAddress: URL(string: "https://host.test/kavita/api/opds/abc-123")!))
        XCTAssertEqual(found.api.base.absoluteString, "https://host.test/kavita")
        XCTAssertEqual(found.apiKey, "abc-123")
        XCTAssertEqual(found.api.opds(apiKey: "abc-123").absoluteString, "https://host.test/kavita/api/opds/abc-123")
        let plain = try XCTUnwrap(KavitaAPI.parse(opdsAddress: URL(string: "http://192.168.1.5:5000/api/opds/k/")!))
        XCTAssertEqual(plain.api.base.absoluteString, "http://192.168.1.5:5000/")
        XCTAssertNil(KavitaAPI.parse(opdsAddress: URL(string: "https://host.test/opds")!))
        XCTAssertNil(KavitaAPI.parse(opdsAddress: URL(string: "https://host.test/api/opds")!))
    }

    func testURLsAndBodies() throws {
        let api = KavitaAPI(base: URL(string: "https://host.test/")!)
        XCTAssertEqual(api.authenticate(apiKey: "K").absoluteString,
                       "https://host.test/api/Plugin/authenticate?apiKey=K&pluginName=Reader")
        XCTAssertEqual(api.progress(chapter: 4).absoluteString, "https://host.test/api/reader/get-progress?chapterId=4")
        XCTAssertEqual(api.saveProgress.path, "/api/reader/progress")
        let ids = KavitaIDs(libraryId: 1, seriesId: 2, volumeId: 3, chapterId: 4)
        XCTAssertEqual(String(decoding: KavitaAPI.progressBody(ids, index: 5, count: 9), as: UTF8.self),
                       #"{"chapterId":4,"libraryId":1,"pageNum":5,"seriesId":2,"volumeId":3}"#)
        // The last page goes up as the page count, which is what marks the chapter read.
        XCTAssertEqual(String(decoding: KavitaAPI.progressBody(ids, index: 8, count: 9), as: UTF8.self),
                       #"{"chapterId":4,"libraryId":1,"pageNum":9,"seriesId":2,"volumeId":3}"#)
        XCTAssertEqual(KavitaAPI.token(from: Data(#"{"token":"jwt","refreshToken":"r"}"#.utf8)), "jwt")
        XCTAssertEqual(KavitaAPI.pageNum(from: Data(#"{"pageNum":7}"#.utf8)), 7)
        XCTAssertNil(KavitaAPI.pageNum(from: Data("nope".utf8)))
    }

    func testStreamLinkInOPDSEntry() throws {
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom" xmlns:pse="http://vaemendis.net/opds-pse/ns"><title>S</title>
        <entry><title>Ch 1</title><id>c</id>
        <link rel="http://vaemendis.net/opds-pse/stream" pse:count="12" type="image/jpeg"
         href="/api/opds/K/image?libraryId=1&amp;seriesId=2&amp;volumeId=3&amp;chapterId=4&amp;pageNumber={pageNumber}&amp;apiKey=K"/>
        </entry></feed>
        """
        let feed = try OPDSParser.parse(Data(xml.utf8), url: URL(string: "https://host.test/api/opds/K")!)
        let stream = try XCTUnwrap(feed.entries[0].stream)
        XCTAssertEqual(stream.count, 12)
        XCTAssertEqual(stream.page(7).absoluteString,
                       "https://host.test/api/opds/K/image?libraryId=1&seriesId=2&volumeId=3&chapterId=4&apiKey=K&pageNumber=7")
        XCTAssertEqual(KavitaIDs(streamURL: stream.url), KavitaIDs(libraryId: 1, seriesId: 2, volumeId: 3, chapterId: 4))
        XCTAssertTrue(feed.entries[0].acquisitions.isEmpty)
    }

    /// A page count no book has is not believed: the entry gets no stream, and its download link still works.
    func testAbsurdStreamPageCountIsIgnored() throws {
        func feed(count: String) throws -> OPDSFeed {
            let xml = """
            <feed xmlns="http://www.w3.org/2005/Atom" xmlns:pse="http://vaemendis.net/opds-pse/ns"><title>S</title>
            <entry><title>Ch 1</title><id>c</id>
            <link rel="http://vaemendis.net/opds-pse/stream" pse:count="\(count)" type="image/jpeg" href="/image?pageNumber={pageNumber}"/>
            <link rel="http://opds-spec.org/acquisition" type="application/zip" href="/download/1"/>
            </entry></feed>
            """
            return try OPDSParser.parse(Data(xml.utf8), url: URL(string: "https://host.test/opds")!)
        }
        XCTAssertEqual(try feed(count: "\(OPDSStream.maxPages)").entries[0].stream?.count, OPDSStream.maxPages)
        for absurd in ["\(OPDSStream.maxPages + 1)", "\(Int.max)"] {
            let entry = try feed(count: absurd).entries[0]
            XCTAssertNil(entry.stream, absurd)
            XCTAssertEqual(entry.acquisitions.count, 1)
        }
    }

    func testCacheKeyIsPerServerAndPathSafe() throws {
        let a = KavitaAPI(base: URL(string: "https://a.test")!), b = KavitaAPI(base: URL(string: "https://b.test")!)
        XCTAssertNotEqual(a.cacheKey(chapter: 4), b.cacheKey(chapter: 4))
        XCTAssertEqual(a.cacheKey(chapter: 4)?.count, 64)
        XCTAssertNil(KavitaIDs(streamURL: URL(string: "https://a.test/image?libraryId=1&seriesId=2&volumeId=3&chapterId=../x")!))
    }
}
