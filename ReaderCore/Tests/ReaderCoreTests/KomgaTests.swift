import XCTest
@testable import ReaderCore

final class KomgaTests: XCTestCase {
    private let api = KomgaAPI(base: URL(string: "https://host.test/komga/")!)

    func testURLs() {
        XCTAssertEqual(api.libraries?.absoluteString, "https://host.test/komga/api/v1/libraries")
        XCTAssertEqual(api.series(library: "L1", page: 2)?.absoluteString,
                       "https://host.test/komga/api/v1/series?library_id=L1&page=2&size=50")
        XCTAssertEqual(api.page(book: "B", number: 3)?.path, "/komga/api/v1/books/B/pages/3")
        XCTAssertEqual(api.file(book: "B")?.path, "/komga/api/v1/books/B/file")
        XCTAssertEqual(api.book(id: "B")?.path, "/komga/api/v1/books/B")
        XCTAssertNil(api.book(id: "a/b"))
        XCTAssertTrue(api.books(series: "S", page: 0)?.absoluteString.hasSuffix("sort=metadata.numberSort,asc") ?? false)
    }

    func testSimilarSeriesRanksSharedGenresAndAuthors() {
        func make(_ id: String, _ genres: [String], _ authors: [String] = []) -> KomgaSeries {
            KomgaSeries(id: id, name: id, booksCount: 1, metadata: .init(title: nil, status: nil, genres: genres, tags: nil),
                        booksMetadata: .init(authors: authors.map { .init(name: $0, role: nil) }))
        }
        let me = make("me", ["Fantasy", "Drama"], ["Mika"])
        let all = [me, make("none", ["Sports"]), make("one", ["fantasy"]), make("two", ["Drama"], ["MIKA"]), make("b", ["Drama"]), make("a", ["Drama"])]
        XCTAssertEqual(me.similar(in: all).map(\.id), ["two", "a", "b", "one"])
        XCTAssertEqual(me.similar(in: all, limit: 2).map(\.id), ["two", "a"])
        XCTAssertTrue(make("x", []).similar(in: all).isEmpty)
        XCTAssertEqual(api.someSeries?.absoluteString, "https://host.test/komga/api/v1/series?page=0&size=200")
    }

    func testLatestBooksURL() {
        XCTAssertEqual(api.latestBooks?.absoluteString, "https://host.test/komga/api/v1/books/latest?page=0&size=50")
    }

    func testHostileIDsAreRejected() {
        for bad in ["../../../Documents/x", "a/b", "", "a b", "é"] {
            XCTAssertFalse(KomgaAPI.isValidID(bad), bad)
            XCTAssertNil(api.page(book: bad, number: 1))
            XCTAssertNil(api.books(series: bad, page: 0))
            XCTAssertNil(api.cacheKey(book: bad))
        }
        XCTAssertTrue(KomgaAPI.isValidID("0A1b2C"))
    }

    func testCacheKeyIsPerServer() throws {
        let other = KomgaAPI(base: URL(string: "https://other.test/")!)
        let key = try XCTUnwrap(api.cacheKey(book: "B1"))
        XCTAssertNotEqual(key, other.cacheKey(book: "B1"))
        XCTAssertEqual(key, api.cacheKey(book: "B1"))
        XCTAssertTrue(KomgaAPI.isValidID(String(key.prefix(64))))
    }

    func testDecodeBooks() throws {
        let json = Data("""
        {"content":[
          {"id":"a","name":"Vol 1","media":{"pagesCount":10},"metadata":{"title":"Volume One"},"readProgress":{"page":4,"completed":false,"readDate":"x"}},
          {"id":"b","name":"Vol 2","media":{"pagesCount":10},"readProgress":{"page":10,"completed":true}},
          {"id":"c","name":"Vol 3","media":{"pagesCount":10}}],"last":true,"number":0}
        """.utf8)
        let books = try JSONDecoder().decode(KomgaPage<KomgaBook>.self, from: json).content
        XCTAssertEqual(books.map(\.title), ["Volume One", "Vol 2", "Vol 3"])
        XCTAssertEqual(books.map(\.startIndex), [3, 0, 0])
        XCTAssertEqual(books.map(\.statusText), ["Page 4 of 10", "Read", "Unread"])
    }

    func testSeriesExtras() throws {
        let json = #"{"id":"s","name":"raw","booksCount":2,"metadata":{"status":"ONGOING","genres":["Fantasy","Drama"]},"booksMetadata":{"authors":[{"name":"Pencil","role":"penciller"},{"name":"Mika","role":"writer"},{"name":"Pencil","role":"cover"}]}}"#
        let series = try JSONDecoder().decode(KomgaSeries.self, from: Data(json.utf8))
        XCTAssertEqual(series.statusText, "Ongoing")
        XCTAssertEqual(series.authorText, "Mika, Pencil")
        XCTAssertEqual(series.genreChips, ["Fantasy", "Drama"])
        XCTAssertEqual(api.seriesPage("s")?.absoluteString, "https://host.test/komga/series/s")
        XCTAssertNil(api.seriesPage("../x"))
        let bare = try JSONDecoder().decode(KomgaSeries.self, from: Data(#"{"id":"s","name":"raw","booksCount":0}"#.utf8))
        XCTAssertNil(bare.statusText)
        XCTAssertNil(bare.authorText)
        XCTAssertEqual(bare.genreChips, [])
    }

    func testDecodeSeriesAndLibraries() throws {
        let series = try JSONDecoder().decode(KomgaPage<KomgaSeries>.self, from: Data(
            #"{"content":[{"id":"s","name":"raw","booksCount":2,"metadata":{"title":"Nice"}}],"last":false}"#.utf8))
        XCTAssertEqual(series.content[0].title, "Nice")
        XCTAssertFalse(series.last)
        let libraries = try JSONDecoder().decode([KomgaLibrary].self, from: Data(#"[{"id":"1","name":"Manga"}]"#.utf8))
        XCTAssertEqual(libraries[0].name, "Manga")
    }

    func testProgressBody() throws {
        let mid = try JSONDecoder().decode(KomgaReadProgress.self, from: KomgaAPI.progressBody(index: 1, count: 3))
        XCTAssertEqual(mid, KomgaReadProgress(page: 2, completed: false))
        let end = try JSONDecoder().decode(KomgaReadProgress.self, from: KomgaAPI.progressBody(index: 2, count: 3))
        XCTAssertEqual(end, KomgaReadProgress(page: 3, completed: true))
    }
}
