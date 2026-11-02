import Foundation
import Testing
@testable import ReaderCore

/// The Library's faster paths give the same answers as the slower ones they replace.
@Suite struct LibraryFastPathTests {
    private let day = Date(timeIntervalSince1970: 1_700_000_000)

    private func library(_ count: Int) -> [LibrarySeries] {
        let names = ["Vol 10", "vol 2", "Ashen Tide", "ashen tide", "Überflieger", "Glass Garden 01", "Glass Garden 1", "템빨", "Zeta", "alpha 3", "Alpha 20"]
        let categories: [String?] = [nil, "c1", "c2", "c3"]
        let saved = (0..<count).map { index in
            LibrarySavedInput(
                id: "s\(index)", title: "\(names[index % names.count]) \(index % 7)",
                alternativeTitles: index % 3 == 0 ? ["Alt \(index)", "Ünder \(index % 5)"] : [],
                addedAt: day.addingTimeInterval(Double(index)), lastReadAt: nil,
                categoryID: categories[index % categories.count], source: .external,
                lastChapter: index % 4, chapterCount: index % 6, onHold: false
            )
        }
        return LibraryCatalog.series(chapters: [], saved: saved)
    }

    @Test func tabCountsMatchFilteringEachTab() {
        let all = library(200)
        let categories = [(id: "c1", name: "One"), (id: "c2", name: "Two"), (id: "c3", name: "Three"), (id: "gone", name: "Empty")]
        for query in ["", "a", "ALT", "ünder 3", "zzz"] {
            let tabs = LibraryCatalog.tabs(series: all, categories: categories, filters: .empty, query: query)
            #expect(tabs.map(\.title) == ["All", "Default", "One", "Two", "Three", "Empty"])
            for tab in tabs {
                let expected = LibraryCatalog.filtered(all, category: tab.filter, filters: .empty, query: query).count
                #expect(tab.count == expected, "\(tab.title) for “\(query)”")
            }
            let shown = LibraryCatalog.tabs(series: all, categories: categories, filters: .empty, query: query, includesDefault: false)
            #expect(shown.map(\.title) == ["All", "One", "Two", "Three", "Empty"])
            #expect(shown.map(\.count) == tabs.filter { $0.filter != .uncategorized }.map(\.count))
        }
    }

    @Test func tabCountsFollowTheSideAndFilters() {
        let all = library(60)
        let filters = LibraryFilters(unread: .include)
        let tabs = LibraryCatalog.tabs(series: all, type: .manga, categories: [(id: "c1", name: "One")], filters: filters, query: "")
        for tab in tabs {
            #expect(tab.count == LibraryCatalog.filtered(all, type: .manga, category: tab.filter, filters: filters, query: "").count)
        }
        let novels = LibraryCatalog.tabs(series: all, type: .novel, categories: [], filters: .empty, query: "")
        #expect(novels.allSatisfy { $0.count == 0 })
    }

    @Test func titleSortMatchesNaturalCompare() {
        let all = library(120)
        for reversed in [false, true] {
            let sorted = LibraryCatalog.sorted(all, by: LibraryOrdering(sort: .title, reversed: reversed))
            let expected = all.sorted { lhs, rhs in
                let rank = naturalCompare(lhs.title, rhs.title)
                let directed = reversed ? -rank : rank
                if directed == 0 { return lhs.id < rhs.id }
                return directed < 0
            }
            #expect(sorted.map(\.id) == expected.map(\.id))
        }
    }

    @Test func searchMatchesTheOldComparison() {
        let titles = [
            "Overgeared", "템빨", "The Greatest Estate Developer", "Pokémon Adventures", "ÜBERFLIEGER",
            "Ωmega", "東京喰種", "ソードアート・オンライン", "Αθήνα", "Système",
        ]
        let queries = [
            "over", "OVER", "템", "estate dev", "pokémon", "POKÉMON", "pokemon", "über", "überflieger", "ωmega",
            "東京", "アート", "αθ", "ΑΘΉΝΑ", "systeme", "SYSTÈME", "zzz", "e",
        ]
        for title in titles {
            for query in queries {
                let old = title.localizedCaseInsensitiveContains(query)
                #expect(TitleSearch.matches(TitleSearch.Query(query), title: title) == old, "“\(query)” in “\(title)”")
            }
        }
    }

    @Test func searchLooksInAlternativeTitlesButNotAcrossThem() {
        #expect(TitleSearch.matches(TitleSearch.Query("loco"), title: "Estate", alternativeTitles: ["Loco Frontera"]))
        // The titles are joined for the byte search; a query must not run from one into the next.
        #expect(!TitleSearch.matches(TitleSearch.Query("estateloco"), title: "Estate", alternativeTitles: ["Loco"]))
    }

    @Test func byteSearch() {
        let text = Array("abcabd".utf8)
        #expect(TitleSearch.contains(text, Array("abd".utf8)))
        #expect(TitleSearch.contains(text, Array("abcabd".utf8)))
        #expect(!TitleSearch.contains(text, Array("abcabde".utf8)))
        #expect(!TitleSearch.contains(text, Array("bb".utf8)))
        #expect(TitleSearch.contains(text, []))
    }
}
