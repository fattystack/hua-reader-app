import XCTest
@testable import ReaderCore

final class SourceFilterTests: XCTestCase {
    /// Asura Scans' list as the engine sends it once its genres have loaded.
    private let asura = """
        [{"type":"sort","name":"Sort By","values":["Latest Update","Popular","Rating","A-Z","Newest"],"sort":{"index":0,"ascending":false}},
         {"type":"select","name":"Status","values":["All","Ongoing","Completed"],"state":0},
         {"type":"separator","name":""},
         {"type":"header","name":"Pick some"},
         {"type":"group","name":"Genres","filters":[{"type":"checkbox","name":"Action","checked":false},{"type":"tristate","name":"Gore","state":0}]},
         {"type":"text","name":"Min Chapters","text":""},
         {"type":"other","name":"Odd"},
         {"type":"sort","name":"Order","values":["New","Old"],"sort":null}]
        """

    private func decode(_ json: String) throws -> [SourceFilter] {
        try JSONDecoder().decode([SourceFilter].self, from: Data(json.utf8))
    }

    func testDecodesEveryKind() throws {
        let list = try decode(asura)
        XCTAssertEqual(list.map(\.kind), [.sort, .select, .separator, .header, .group, .text, .other, .sort])
        XCTAssertEqual(list[0].sort, SourceFilter.SortChoice(index: 0, ascending: false))
        XCTAssertEqual(list[1].selectedValue, "All")
        XCTAssertEqual(list[4].filters.map(\.name), ["Action", "Gore"])
        XCTAssertNil(list[7].sort)
        XCTAssertFalse(list[6].isShown)
        XCTAssertTrue(list[4].isShown)
    }

    func testUnknownTypeIsKeptAsOther() throws {
        let list = try decode(#"[{"type":"autocomplete","name":"Tags"}]"#)
        XCTAssertEqual(list.first?.kind, .other)
        XCTAssertEqual(list.first?.name, "Tags")
    }

    /// The engine reads states back by kind; an encoded list decodes to the same filters.
    func testRoundTripsAndSendsOnlyTheKindsKeys() throws {
        var list = try decode(asura)
        list[1].state = 2
        list[4].filters[0].checked = true
        list[4].filters[1].triState = .exclude
        list[5].text = "20"
        let data = try JSONEncoder().encode(list)
        XCTAssertEqual(try JSONDecoder().decode([SourceFilter].self, from: data), list)
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(Set(raw[5].keys), ["type", "name", "text"])
        XCTAssertEqual(Set(raw[3].keys), ["type", "name"])
        XCTAssertEqual(list[4].filters[1].state, 2)
    }

    /// mihon's sort rows: the chosen one flips, another takes the current direction, ascending when none was chosen.
    func testSortTapsFollowMihon() throws {
        var list = try decode(asura)
        list[0].chooseSort(0)
        XCTAssertEqual(list[0].sort, SourceFilter.SortChoice(index: 0, ascending: true))
        list[0].chooseSort(2)
        XCTAssertEqual(list[0].sort, SourceFilter.SortChoice(index: 2, ascending: true))
        list[0].chooseSort(9)
        XCTAssertEqual(list[0].sort, SourceFilter.SortChoice(index: 2, ascending: true), "out of range is ignored")
        list[7].chooseSort(1)
        XCTAssertEqual(list[7].sort, SourceFilter.SortChoice(index: 1, ascending: true))
    }

    func testTriStateCycleIsIgnoreIncludeExclude() {
        var gore = SourceFilter(kind: .tristate, name: "Gore")
        gore.triState = gore.triState.cycled
        XCTAssertEqual(gore.state, 1)
        gore.triState = gore.triState.cycled
        XCTAssertEqual(gore.state, 2)
        gore.triState = gore.triState.cycled
        XCTAssertEqual(gore.state, 0)
    }

    /// A saved search reopened against today's list: states land where kind and name still match, the rest stay default.
    func testSavedStatesApplyByPlaceWhereTheyStillMatch() throws {
        var saved = try decode(asura)
        saved[0].sort = SourceFilter.SortChoice(index: 3, ascending: true)
        saved[1].state = 2
        saved[4].filters[0].checked = true
        saved[5].text = "10"

        // The source has since renamed Status and added a genre at the end.
        var fresh = try decode(asura)
        fresh[1].name = "Publication"
        fresh[4].filters.append(SourceFilter(kind: .checkbox, name: "Romance"))

        let applied = SourceFilter.applying(saved, to: fresh)
        XCTAssertEqual(applied[0].sort, SourceFilter.SortChoice(index: 3, ascending: true))
        XCTAssertEqual(applied[1].state, 0, "renamed filter keeps its default")
        XCTAssertEqual(applied[4].filters.map(\.checked), [true, false, false])
        XCTAssertEqual(applied[5].text, "10")
        XCTAssertEqual(applied.count, fresh.count)
    }

    func testSavedSelectWithNewOptionsKeepsTheDefault() throws {
        var saved = try decode(asura)
        saved[1].state = 2
        var fresh = try decode(asura)
        fresh[1].values = ["All", "Completed"]
        XCTAssertEqual(SourceFilter.applying(saved, to: fresh)[1].state, 0)
    }

    func testSavingReplacesTheSameNameAndSortsByName() {
        let filters: [SourceFilter] = []
        var list = SavedSourceSearch.adding(SavedSourceSearch(name: "Romance", query: "", filters: filters), to: [])
        list = SavedSourceSearch.adding(SavedSourceSearch(name: "action", query: "", filters: filters), to: list)
        list = SavedSourceSearch.adding(SavedSourceSearch(name: "ROMANCE", query: "love", filters: filters), to: list)
        XCTAssertEqual(list.map(\.name), ["action", "ROMANCE"])
        XCTAssertEqual(list.last?.query, "love")
    }

    // MARK: A genre held on a series page

    /// Hive Scans' shape: a Genres group of checkboxes, after Status / Type / Sort selects.
    private let hive = """
        [{"type":"select","name":"Status","values":["ALL","Ongoing","Completed"],"state":0},
         {"type":"select","name":"Type","values":["ALL","Manga","Manhwa","Manhua"],"state":0},
         {"type":"header","name":"Genres filter may not work for all sources"},
         {"type":"group","name":"Genres","filters":[{"type":"checkbox","name":"Acting","checked":false},
           {"type":"checkbox","name":"Shounen","checked":false},{"type":"checkbox","name":"School-Life","checked":false},
           {"type":"checkbox","name":"Sci-fi","checked":false}]}]
        """

    func testGenreChecksTheSourcesOwnBox() throws {
        let list = try decode(hive)
        let picked = try XCTUnwrap(SourceFilter.selectingGenre("shounen", in: list))
        XCTAssertEqual(picked[3].filters.map(\.checked), [false, true, false, false])
        XCTAssertEqual(picked[0], list[0], "other filters keep their defaults")
        XCTAssertEqual(picked[1], list[1])
    }

    func testGenreMatchIgnoresSpacingPunctuationAndAccents() throws {
        let list = try decode(hive)
        XCTAssertEqual(SourceFilter.selectingGenre(" School Life ", in: list)?[3].filters[2].checked, true)
        XCTAssertEqual(SourceFilter.selectingGenre("Sci Fi", in: list)?[3].filters[3].checked, true)
        XCTAssertEqual(SourceFilter.selectingGenre("SHÓUNEN", in: list)?[3].filters[1].checked, true)
    }

    func testGenreIncludesATriStateAndChoosesASelectOption() throws {
        let list = try decode(asura)
        XCTAssertEqual(SourceFilter.selectingGenre("Gore", in: list)?[4].filters[1].triState, .include)
        let typed = try XCTUnwrap(SourceFilter.selectingGenre("Manhwa", in: try decode(hive)))
        XCTAssertEqual(typed[1].selectedValue, "Manhwa")
    }

    func testGenreTheSourceDoesNotListIsNil() throws {
        XCTAssertNil(SourceFilter.selectingGenre("Isekai", in: try decode(hive)))
        XCTAssertNil(SourceFilter.selectingGenre("  ", in: try decode(hive)))
        XCTAssertNil(SourceFilter.selectingGenre("Action", in: []))
    }

    /// A lone checkbox outside a group is a switch such as "Hide completed", not a genre.
    func testGenreSkipsCheckboxesOutsideGroups() throws {
        let list = [SourceFilter(kind: .checkbox, name: "Completed")]
        XCTAssertNil(SourceFilter.selectingGenre("Completed", in: list))
    }
}
