#if DEBUG
import Foundation
import os
import ReaderCore
import UIKit

/// `-UITestExternalRepoFixture` or `-UITestExternalSourceFixture`: every installed package answers from this fake source,
/// so UI tests never run a real package.
struct ExternalSourceFixture: ExternalSourceAdapter {
    static var isActive: Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-UITestExternalSourceFixture") || args.contains("-UITestExternalRepoFixture")
    }

    /// `-UITestSlowPages`: chapters have 8 pages and each takes a moment, so the reader opens while the rest is still downloading.
    static var slowPages: Bool { ProcessInfo.processInfo.arguments.contains("-UITestSlowPages") }
    /// `-UITestFlakyPage`: the 7th page of a chapter fails the first time it is asked for (a network drop), then works.
    static var flakyPage: Bool { ProcessInfo.processInfo.arguments.contains("-UITestFlakyPage") }
    /// `-UITestLongSeries`: 400 chapters of 20 pages (Asura Scans' Overgeared has 349), and a page list and each page
    /// take 250 ms, about what Asura Scans takes, so moving between chapters can be timed.
    static var longSeries: Bool { ProcessInfo.processInfo.arguments.contains("-UITestLongSeries") }
    private static let dropped = OSAllocatedUnfairLock(initialState: false)

    static let estate = "The Greatest Estate Developer"
    static let titles = ["Fixture Popular One", "Fixture Popular Two", "Fixture Popular Three", "Fixture Popular Four", "Fixture Popular Five", estate]

    static let longDescription = """
        A made-up series for tests. Its hero finds a broken sword and a glitching forge, and every swing makes him stronger. \
        Kings and guilds start to notice the blacksmith who never sleeps. Each volume raises the stakes a little more. \
        Along the way he collects friends, rivals and an unreasonable amount of armour. The truth behind the forge waits at the end.

        Alternative Titles:
        템빨 • Overgeared • Grid's Item Peak • テムパル • 装备之神 • Во всеоружии
        """

    /// The Greatest Estate Developer as Asura Scans sends it: a stats line, the summary, then the translated titles as a plain dash list.
    static let estateDescription = """
        Rank: #3 • Rating: 9.91 • Bookmarks: 117.8K

        When civil engineering student Suho Kim falls asleep reading a fantasy novel, he wakes up as a character in the book! \
        Suho is now in the body of Lloyd Frontera, a lazy noble who loves to drink, and whose family is in a mountain of debt. \
        Using his engineering knowledge, Suho designs inventions to avert the terrible future that lies in wait for him. \
        With the help of a giant hamster, a knight, and the world’s magic, can Suho dig his new family out of debt and build a better future?


        """ + [
        "O Melhor Engenheiro Do Mundo", "Система всемогущего дизайнера", "ยอดสถาปนิกผู้พิทักษ์อาณาจักร", "The Greatest Estate Designer",
        "Bậc Thầy Thiết Kế Điền Trang", "史诗级领地设计师", "史上最高の領地設計士", "Loco Frontera", "역대급 영지 설계사",
        "Yeogdaegeub Yeongji Seolgyesa", "El mejor desarrollador inmobiliario", "The World's Best Engineer", "El Mejor Ingeniero del Mundo",
        "역영설", "The Greatest Estate Builder", "The Greatest Estate Contractor", "The Greatest Territory Designer",
        "Yeokdaegeup Yeongji Seolgyesa", "TGED", "史上第一领地设计师", "Самый выдающийся проектировщик недвижимости", "أعظم مطور عقاري",
        "Kỷ Lục Gia Thiết Kế Lãnh Địa", "Đại Số Lượng Lãnh Địa Thiết Kế Sư", "Le Plus Grand Développeur de Domaine",
        "El Mejor Diseñador de Fincas", "El Mejor Desarrollador de Fincas", "O Maior Desenvolvedor de Propriedades",
        "Pengembang Real Estat Terhebat", "นักออกแบบที่ดินที่ยิ่งใหญ่ที่สุด",
    ].map { "- \($0)" }.joined(separator: "\n")

    private func series(_ title: String) -> ExternalSeries {
        let description: String, genre: String
        switch title {
        case Self.titles[0]: (description, genre) = (Self.longDescription, "Action, Adventure, Fantasy, Shounen, Game, Reincarnation, Virtual Reality")
        case Self.estate: (description, genre) = (Self.estateDescription, "Manhwa, Action, Adventure, Comedy, Fantasy")
        // Nothing but a stats line and no genres: the header shows the stats, and there is no description.
        case Self.titles[3]: (description, genre) = ("Rank: #3 • Rating: 9.91", "")
        default: (description, genre) = ("A made-up series for tests.", "")
        }
        return ExternalSeries(title: title, author: "Fixture Author", description: description, genre: genre, status: 1,
                              thumbnail_url: "https://external.test/cover/\(title.count)",
                              url: "/series/\(title.lowercased().replacingOccurrences(of: " ", with: "-"))")
    }

    func sources() async throws -> [ExternalSourceInfo] {
        [ExternalSourceInfo(index: 0, name: "Fixture Source", lang: "en", baseURL: "https://fixture.example")]
    }
    func popular(source: Int, page: Int) async throws -> ExternalSeriesPage {
        ExternalSeriesPage(has_next: false, mangas: page == 1 ? Self.titles.map(series) : [])
    }
    func latest(source: Int, page: Int) async throws -> ExternalSeriesPage {
        ExternalSeriesPage(has_next: false, mangas: page == 1 ? [series("Fixture Latest")] : [])
    }
    func search(source: Int, page: Int, query: String) async throws -> ExternalSeriesPage {
        if query == "hang" { try await Task.sleep(for: .seconds(3600)) }
        // Genres match too, so a genre held on a series page finds something.
        let found = Self.titles.map(series).filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.genre.localizedCaseInsensitiveContains(query)
        }
        return ExternalSeriesPage(has_next: false, mangas: page == 1 ? found : [])
    }

    /// One of each kind the filter sheet draws, shaped like Asura Scans' list.
    static let filterList: [SourceFilter] = [
        SourceFilter(kind: .sort, name: "Sort By", values: ["Latest Update", "Popular", "A-Z"], sort: SourceFilter.SortChoice(index: 0, ascending: false)),
        SourceFilter(kind: .select, name: "Status", values: ["All", "Ongoing", "Completed"]),
        SourceFilter(kind: .group, name: "Genres", filters: ["Action", "Romance", "Comedy"].map { SourceFilter(kind: .checkbox, name: $0) }),
        SourceFilter(kind: .group, name: "Tags", filters: ["Gore", "Isekai"].map { SourceFilter(kind: .tristate, name: $0) }),
        SourceFilter(kind: .separator, name: ""),
        SourceFilter(kind: .text, name: "Min Chapters"),
    ]

    func filters(source: Int) async throws -> [SourceFilter] { Self.filterList }

    /// Status Completed leaves the one finished series; the Romance genre leaves Fixture Popular Two.
    func search(source: Int, page: Int, query: String, filters: [SourceFilter]?) async throws -> ExternalSeriesPage {
        guard page == 1 else { return ExternalSeriesPage(has_next: false, mangas: []) }
        var titles = query.isEmpty ? Self.titles : Self.titles.filter { $0.localizedCaseInsensitiveContains(query) }
        let list = filters ?? Self.filterList
        if list.first(where: { $0.name == "Status" })?.selectedValue == "Completed" { titles = titles.filter { $0 == Self.estate } }
        if list.first(where: { $0.name == "Genres" })?.filters.first(where: { $0.name == "Romance" })?.checked == true {
            titles = titles.filter { $0 == Self.titles[1] }
        }
        return ExternalSeriesPage(has_next: false, mangas: titles.map(series))
    }
    func update(source: Int, series: ExternalSeries, chapters: [ExternalChapter]) async throws -> ExternalUpdate {
        let count = Self.longSeries ? 400 : 2
        return ExternalUpdate(manga: series, chapters: (1...count).reversed().map {
            ExternalChapter(name: "Chapter \($0)", url: series.url + "/\($0)", date_upload: Self.longSeries ? 1_700_000_000_000 - Int64(count - $0) * 86_400_000 : $0 == 2 ? 1_700_000_000_000 : 0, scanlator: "")
        })
    }
    func pages(source: Int, chapter: ExternalChapter) async throws -> [ExternalPage] {
        if Self.longSeries { try await Task.sleep(for: .milliseconds(250)) }
        return (0..<(Self.slowPages ? 8 : Self.longSeries ? 20 : 3)).map { ExternalPage(index: $0, name: "", url: chapter.url + "/\($0)", image_url: "https://external.test/page/\($0)") }
    }
    /// A solid block: indigo for covers, a shade per page so turning pages is visible.
    func image(source: Int, page: ExternalPage) async throws -> Data {
        if Self.slowPages { try await Task.sleep(for: .milliseconds(400)) }
        if Self.longSeries, !page.url.isEmpty { try await Task.sleep(for: .milliseconds(250)) }
        if Self.flakyPage, page.index == 6, !Self.dropped.withLock({ let was = $0; $0 = true; return was }) {
            throw ExternalSourceError(message: "The network connection was lost.")
        }
        return UIGraphicsImageRenderer(size: CGSize(width: 120, height: 180)).pngData { ctx in
            UIColor.systemIndigo.withAlphaComponent(max(0.2, 1 - CGFloat(page.index) * 0.25)).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 180))
        }
    }
}
#endif
