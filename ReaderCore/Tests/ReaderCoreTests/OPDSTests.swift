import XCTest
@testable import ReaderCore

private let nav = """
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>Home</title>
  <link rel="self" href="/opds" type="application/atom+xml;profile=opds-catalog;kind=navigation"/>
  <entry>
    <title>New</title><id>urn:new</id><content type="text">Recent books</content>
    <link rel="http://opds-spec.org/sort/new" href="new.xml" type="application/atom+xml;profile=opds-catalog;kind=acquisition"/>
  </entry>
</feed>
"""

private let acquisition = """
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>All</title>
  <link rel="search" href="/opensearch.xml" type="application/opensearchdescription+xml"/>
  <link rel="next" href="all?page=2" type="application/atom+xml"/>
  <entry>
    <title>Chapter 1</title><id>urn:1</id>
    <author><name>A. Writer</name></author>
    <summary>First</summary>
    <link rel="http://opds-spec.org/image/thumbnail" href="/t/1.jpg" type="image/jpeg"/>
    <link rel="http://opds-spec.org/acquisition" href="/dl/1.cbz" type="application/vnd.comicbook+zip"/>
  </entry>
  <entry>
    <title>Chapter 2</title><id>urn:2</id>
    <link rel="http://opds-spec.org/acquisition/open-access" href="/dl/2.pdf" type="application/pdf"/>
  </entry>
</feed>
"""

private let json = """
{"metadata":{"title":"JSON Catalog"},
 "links":[{"rel":"search","href":"/search{?query}","templated":true},{"rel":"next","href":"?page=2"}],
 "navigation":[{"href":"/new","title":"New"}],
 "publications":[{"metadata":{"title":"Book","author":[{"name":"X"},"Y"],"description":"D"},
   "links":[{"rel":"http://opds-spec.org/acquisition","href":"b.cbz","type":"application/zip"}],
   "images":[{"href":"c.jpg","type":"image/jpeg"}]}]}
"""

final class OPDSTests: XCTestCase {
    let base = URL(string: "https://example.com/opds/root.xml")!

    func testAtomNavigation() throws {
        let feed = try OPDSParser.parse(Data(nav.utf8), url: base)
        XCTAssertEqual(feed.title, "Home")
        XCTAssertEqual(feed.entries.count, 1)
        XCTAssertEqual(feed.entries[0].navigation, URL(string: "https://example.com/opds/new.xml"))
        XCTAssertEqual(feed.entries[0].summary, "Recent books")
        XCTAssertTrue(feed.entries[0].acquisitions.isEmpty)
    }

    func testAtomAcquisitionPaginationAndSearch() throws {
        let feed = try OPDSParser.parse(Data(acquisition.utf8), url: base)
        XCTAssertEqual(feed.next, URL(string: "https://example.com/opds/all?page=2"))
        XCTAssertEqual(feed.search, .description(URL(string: "https://example.com/opensearch.xml")!))
        let first = feed.entries[0]
        XCTAssertEqual(first.author, "A. Writer")
        XCTAssertEqual(first.thumbnail, URL(string: "https://example.com/t/1.jpg"))
        XCTAssertEqual(first.acquisitions.first?.url, URL(string: "https://example.com/dl/1.cbz"))
        XCTAssertEqual(first.acquisitions.first?.kind, .archive)
        XCTAssertEqual(feed.entries[1].acquisitions.first?.kind, .unsupported("PDF isn't supported yet."))
    }

    func testOpenSearchTemplate() throws {
        let desc = #"<OpenSearchDescription><Url type="application/atom+xml" template="/s?q={searchTerms}&amp;p={startPage?}"/></OpenSearchDescription>"#
        let template = try XCTUnwrap(OPDSParser.openSearchTemplate(Data(desc.utf8)))
        let search = OPDSSearch.template(template, base: URL(string: "https://example.com/opensearch.xml")!)
        XCTAssertEqual(search.url(for: "one piece&x")?.absoluteString, "https://example.com/s?q=one%20piece%26x&p=")
    }

    func testOPDS2() throws {
        let feed = try OPDSParser.parse(Data(json.utf8), url: URL(string: "https://example.com/opds2")!)
        XCTAssertEqual(feed.title, "JSON Catalog")
        XCTAssertEqual(feed.next, URL(string: "https://example.com/opds2?page=2"))
        XCTAssertEqual(feed.search?.url(for: "naruto")?.absoluteString, "https://example.com/search?query=naruto")
        XCTAssertEqual(feed.entries[0].navigation, URL(string: "https://example.com/new"))
        let book = feed.entries[1]
        XCTAssertEqual(book.author, "X, Y")
        XCTAssertEqual(book.thumbnail, URL(string: "https://example.com/c.jpg"))
        XCTAssertEqual(book.acquisitions, [OPDSAcquisition(url: URL(string: "https://example.com/b.cbz")!, mimeType: "application/zip")])
    }

    func testRejectsNonOPDS() {
        for body in ["<html><body/></html>", #"{"a":1}"#, "nope"] {
            XCTAssertThrowsError(try OPDSParser.parse(Data(body.utf8), url: base)) {
                XCTAssertEqual($0 as? OPDSError, .notOPDS)
            }
        }
    }
}
