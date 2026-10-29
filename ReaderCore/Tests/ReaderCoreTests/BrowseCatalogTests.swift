import XCTest
@testable import ReaderCore

final class BrowseCatalogTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func entry(
        _ id: String, _ name: String, _ kind: BrowseSourceKind,
        detail: String = "", pin: Int? = nil, opened: Date? = nil
    ) -> BrowseCatalogEntry {
        BrowseCatalogEntry(id: id, name: name, detail: detail, kind: kind, pinIndex: pin, openedAt: opened)
    }

    func testPinnedThenRecentThenTypeWithoutRepeatingASource() {
        let entries = [
            entry("local", "Files", .local, detail: "iCloud Drive"),
            entry("k-home", "Home", .komga, pin: 1, opened: now),
            entry("k-other", "Other", .komga, opened: now.addingTimeInterval(10)),
            entry("k-archive", "Archive", .komga),
            entry("shelf", "Shelf", .kavita),
            entry("catalog", "Catalog", .opds, opened: now.addingTimeInterval(-10)),
            entry("public", "Public", .opds),
            entry("lantern", "Lantern", .external),
            entry("paper", "Paper", .external, pin: 0, opened: now.addingTimeInterval(50)),
        ]

        let sections = BrowseCatalog.sections(entries, matching: "")
        XCTAssertEqual(sections.map(\.title), ["Pinned", "Recent", "On This Device", "Komga", "Kavita", "OPDS", "External"])
        XCTAssertEqual(sections.map(\.group), [.pinned, .recent, .local, .komga, .kavita, .opds, .external])
        XCTAssertEqual(ids(sections, "Pinned"), ["paper", "k-home"])
        XCTAssertEqual(ids(sections, "Recent"), ["k-other", "catalog"])
        XCTAssertEqual(ids(sections, "On This Device"), ["local"])
        XCTAssertEqual(ids(sections, "Komga"), ["k-archive"])
        XCTAssertEqual(ids(sections, "Kavita"), ["shelf"])
        XCTAssertEqual(ids(sections, "OPDS"), ["public"])
        XCTAssertEqual(ids(sections, "External"), ["lantern"])
        XCTAssertEqual(sections.flatMap(\.entries).map(\.id).count, entries.count)
    }

    func testTypeSectionsFollowTheDesignOrderAndSortByName() {
        let entries = [
            entry("e2", "Paper", .external),
            entry("k2", "Zed", .komga),
            entry("local", "Files", .local),
            entry("k1", "Alpha", .komga),
            entry("o", "Catalog", .opds),
            entry("ka", "Shelf", .kavita),
            entry("e1", "Lantern", .external),
        ]
        let sections = BrowseCatalog.sections(entries, matching: " ")
        XCTAssertEqual(sections.map(\.title), ["On This Device", "Komga", "Kavita", "OPDS", "External"])
        XCTAssertEqual(ids(sections, "Komga"), ["k1", "k2"])
        XCTAssertEqual(ids(sections, "External"), ["e1", "e2"])
    }

    func testOnlyTheNewestOpensStayInRecent() {
        let opened = (0..<BrowseCatalog.recentLimit + 1).map { index in
            entry("s\(index)", "Source \(index)", .komga, opened: now.addingTimeInterval(TimeInterval(index)))
        }
        let sections = BrowseCatalog.sections(opened, matching: "")
        XCTAssertEqual(sections.map(\.title), ["Recent", "Komga"])
        XCTAssertEqual(ids(sections, "Recent"), (1...BrowseCatalog.recentLimit).reversed().map { "s\($0)" })
        XCTAssertEqual(ids(sections, "Komga"), ["s0"])
    }

    func testQueryFiltersEveryTypeAndKeepsTheSection() {
        let entries = [
            entry("local", "Files", .local, detail: "Import from iCloud Drive"),
            entry("home", "Home Server", .komga, detail: "komga.test", pin: 0),
            entry("shelf", "Shelf", .kavita, detail: "kavita.test"),
            entry("catalog", "Public Catalog", .opds, detail: "opds.test"),
            entry("lantern", "Lantern Comics", .external, detail: "English"),
        ]

        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "komga"), "Pinned"), ["home"])
        XCTAssertEqual(BrowseCatalog.sections(entries, matching: "Komga").map(\.title), ["Pinned"])
        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "kavita"), "Kavita"), ["shelf"])
        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "opds"), "OPDS"), ["catalog"])
        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "external"), "External"), ["lantern"])
        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "local"), "On This Device"), ["local"])
        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "icloud"), "On This Device"), ["local"])
        XCTAssertEqual(ids(BrowseCatalog.sections(entries, matching: "english"), "External"), ["lantern"])
        XCTAssertTrue(BrowseCatalog.sections(entries, matching: "nothing like it").isEmpty)
    }

    func testFilteringDoesNotPromoteAnOlderSourceIntoRecent() {
        let newer = (0..<BrowseCatalog.recentLimit).map { index in
            entry("recent\(index)", "Recent \(index)", .opds, opened: now.addingTimeInterval(TimeInterval(index + 1)))
        }
        let sections = BrowseCatalog.sections(newer + [entry("old", "Archive", .komga, opened: now)], matching: "archive")
        XCTAssertEqual(sections.map(\.title), ["Komga"])
        XCTAssertEqual(ids(sections, "Komga"), ["old"])
    }

    private func ids(_ sections: [BrowseCatalogSection], _ title: String) -> [String] {
        sections.first { $0.title == title }?.entries.map(\.id) ?? []
    }
}
