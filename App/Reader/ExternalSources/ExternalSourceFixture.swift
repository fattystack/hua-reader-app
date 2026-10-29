#if DEBUG
import Foundation
import os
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
    private static let dropped = OSAllocatedUnfairLock(initialState: false)

    static let titles = ["Fixture Popular One", "Fixture Popular Two", "Fixture Popular Three", "Fixture Popular Four", "Fixture Popular Five"]

    static let longDescription = """
        A made-up series for tests. Its hero finds a broken sword and a glitching forge, and every swing makes him stronger. \
        Kings and guilds start to notice the blacksmith who never sleeps. Each volume raises the stakes a little more. \
        Along the way he collects friends, rivals and an unreasonable amount of armour. The truth behind the forge waits at the end.

        Alternative Titles:
        템빨 • Overgeared • Grid's Item Peak • テムパル • 装备之神 • Во всеоружии
        """

    private func series(_ title: String) -> ExternalSeries {
        ExternalSeries(title: title, author: "Fixture Author",
                       description: title == Self.titles[0] ? Self.longDescription : "A made-up series for tests.",
                       genre: title == Self.titles[0] ? "Action, Adventure, Fantasy, Shounen, Game, Reincarnation, Virtual Reality" : "", status: 1,
                       thumbnail_url: "https://external.test/cover/\(title.count)", url: "/series/\(title.lowercased().replacingOccurrences(of: " ", with: "-"))")
    }

    func sources() async throws -> [ExternalSourceInfo] { [ExternalSourceInfo(index: 0, name: "Fixture Source", lang: "en")] }
    func popular(source: Int, page: Int) async throws -> ExternalSeriesPage {
        ExternalSeriesPage(has_next: false, mangas: page == 1 ? Self.titles.map(series) : [])
    }
    func latest(source: Int, page: Int) async throws -> ExternalSeriesPage {
        ExternalSeriesPage(has_next: false, mangas: page == 1 ? [series("Fixture Latest")] : [])
    }
    func search(source: Int, page: Int, query: String) async throws -> ExternalSeriesPage {
        if query == "hang" { try await Task.sleep(for: .seconds(3600)) }
        return ExternalSeriesPage(has_next: false, mangas: page == 1 ? Self.titles.filter { $0.localizedCaseInsensitiveContains(query) }.map(series) : [])
    }
    func update(source: Int, series: ExternalSeries, chapters: [ExternalChapter]) async throws -> ExternalUpdate {
        ExternalUpdate(manga: series, chapters: [2, 1].map {
            ExternalChapter(name: "Chapter \($0)", url: series.url + "/\($0)", date_upload: $0 == 2 ? 1_700_000_000_000 : 0, scanlator: "")
        })
    }
    func pages(source: Int, chapter: ExternalChapter) async throws -> [ExternalPage] {
        (0..<(Self.slowPages ? 8 : 3)).map { ExternalPage(index: $0, name: "", url: chapter.url + "/\($0)", image_url: "https://external.test/page/\($0)") }
    }
    /// A solid block: indigo for covers, a shade per page so turning pages is visible.
    func image(source: Int, page: ExternalPage) async throws -> Data {
        if Self.slowPages { try await Task.sleep(for: .milliseconds(400)) }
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
