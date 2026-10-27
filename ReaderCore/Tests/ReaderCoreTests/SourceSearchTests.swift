import XCTest
@testable import ReaderCore

final class SourceSearchTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID()

    func testMergeOrdersByServerListAndDropsEmpty() {
        let merged = SearchGroup.merge([
            SearchGroup(id: c, name: "C", items: ["x"]),
            SearchGroup(id: a, name: "A", error: "down"),
            SearchGroup(id: b, name: "B"),
        ], order: [a, b, c])
        XCTAssertEqual(merged.map(\.name), ["A", "C"])
        XCTAssertEqual(merged[0].error, "down")
    }

    func testOpenSearchTemplateFilling() {
        let search = OPDSSearch.template("/search?q={searchTerms}&p={startPage?}", base: URL(string: "https://h.test/opds/")!)
        XCTAssertEqual(search.url(for: "one piece & co")?.absoluteString, "https://h.test/search?q=one%20piece%20%26%20co&p=")
    }

    func testKomgaSearchAndLatestSeriesURLs() {
        let api = KomgaAPI(base: URL(string: "https://k.test/")!)
        XCTAssertEqual(api.searchSeries("a&b c++")?.absoluteString, "https://k.test/api/v1/series?page=0&search=a%26b%20c%2B%2B&size=20")
        XCTAssertEqual(api.latestSeries(page: 1)?.absoluteString, "https://k.test/api/v1/series/latest?page=1&size=50")
    }

    func testLatestEntryIsFoundByTitle() throws {
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom"><title>Root</title>
        <entry><title>All Series</title><id>1</id><link rel="subsection" href="/all" type="application/atom+xml"/></entry>
        <entry><title>Recently Added</title><id>2</id><link rel="subsection" href="/new" type="application/atom+xml"/></entry>
        </feed>
        """
        let feed = try OPDSParser.parse(Data(xml.utf8), url: URL(string: "https://h.test/")!)
        XCTAssertEqual(feed.latest?.navigation?.path, "/new")
        XCTAssertNil(OPDSFeed(title: "", entries: [OPDSEntry(id: "1", title: "Newton Collection", navigation: URL(string: "https://h.test/n"))]).latest)
    }
}
