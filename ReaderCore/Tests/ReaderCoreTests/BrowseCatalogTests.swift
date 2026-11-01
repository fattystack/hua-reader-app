import XCTest
@testable import ReaderCore

final class BrowseCatalogTests: XCTestCase {
    private func entry(_ id: String, _ name: String, _ kind: BrowseSourceKind, detail: String = "", pin: Int? = nil) -> BrowseCatalogEntry {
        BrowseCatalogEntry(id: id, name: name, detail: detail, kind: kind, pinIndex: pin)
    }

    func testPinnedThenAllSourcesWithoutRepeatingASource() {
        let entries = [
            entry("local", "Files", .local, detail: "On this device"),
            entry("k-home", "Home", .komga, pin: 1),
            entry("k-other", "Other", .komga),
            entry("shelf", "Shelf", .kavita),
            entry("catalog", "Catalog", .opds),
            entry("lantern", "Lantern", .external),
            entry("paper", "Paper", .external, pin: 0),
        ]

        let sections = BrowseCatalog.sections(entries, matching: "")
        XCTAssertEqual(sections.map(\.title), ["Pinned", "Manga sources"])
        XCTAssertEqual(sections.map(\.group), [.pinned, .all])
        XCTAssertEqual(ids(sections, "Pinned"), ["paper", "k-home"])
        XCTAssertEqual(ids(sections, "Manga sources"), ["local", "catalog", "lantern", "k-other", "shelf"])
        XCTAssertEqual(sections.flatMap(\.entries).map(\.id).count, entries.count)
    }

    func testAllSourcesLeadsWithFilesThenSortsByNameAcrossTypes() {
        let entries = [
            entry("e2", "Paper", .external),
            entry("k2", "Zed", .komga),
            entry("local", "Files", .local),
            entry("k1", "Alpha", .komga),
            entry("o", "Catalog 10", .opds),
            entry("o2", "Catalog 9", .opds),
            entry("ka", "Shelf", .kavita),
        ]
        let sections = BrowseCatalog.sections(entries, matching: " ")
        XCTAssertEqual(sections.map(\.title), ["Manga sources"])
        XCTAssertEqual(ids(sections, "Manga sources"), ["local", "k1", "o2", "o", "e2", "ka", "k2"])
    }

    func testNoPinnedSectionWithoutPins() {
        let sections = BrowseCatalog.sections([entry("local", "Files", .local), entry("k", "Home", .komga)], matching: "")
        XCTAssertEqual(sections.map(\.group), [.all])
    }

    func testEveryPinnedSourceHidesTheAllSection() {
        let sections = BrowseCatalog.sections([entry("local", "Files", .local, pin: 0)], matching: "")
        XCTAssertEqual(sections.map(\.group), [.pinned])
    }

    func testQueryFiltersEveryTypeAndKeepsTheSection() {
        let entries = [
            entry("local", "Files", .local, detail: "On this device"),
            entry("home", "Home Server", .komga, detail: "komga.test", pin: 0),
            entry("shelf", "Shelf", .kavita, detail: "kavita.test"),
            entry("catalog", "Public Catalog", .opds, detail: "opds.test"),
            entry("lantern", "Lantern Comics", .external, detail: "English"),
        ]

        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "komga"), "Pinned"), ["home"])
        XCTAssertEqual(BrowseCatalog.sections(entries, matching: "Komga").map(\.title), ["Pinned"])
        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "kavita"), "Manga sources"), ["shelf"])
        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "opds"), "Manga sources"), ["catalog"])
        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "external"), "Manga sources"), ["lantern"])
        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "local"), "Manga sources"), ["local"])
        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "device"), "Manga sources"), ["local"])
        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "english"), "Manga sources"), ["lantern"])
        XCTAssertEqual(BrowseCatalog.sections(entries, matching: "shelf").map(\.title), ["Manga sources"])
        XCTAssertTrue(BrowseCatalog.sections(entries, matching: "nothing like it").isEmpty)
    }

    private func ids(_ sections: [BrowseCatalogSection], _ title: String) -> [String] {
        sections.first { $0.title == title }?.entries.map(\.id) ?? []
    }
}
