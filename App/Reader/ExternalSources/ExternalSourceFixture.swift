#if DEBUG
import Foundation
import UIKit

/// `-UITestExternalRepoFixture` or `-UITestExternalSourceFixture`: every installed package answers from this fake source,
/// so UI tests never run a real package.
struct ExternalSourceFixture: ExternalSourceAdapter {
    static var isActive: Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-UITestExternalSourceFixture") || args.contains("-UITestExternalRepoFixture")
    }

    static let titles = ["Fixture Popular One", "Fixture Popular Two", "Fixture Popular Three", "Fixture Popular Four", "Fixture Popular Five"]

    private func series(_ title: String) -> ExternalSeries {
        ExternalSeries(title: title, author: "Fixture Author", description: "A made-up series for tests.", status: 1,
                       thumbnail_url: "https://external.test/cover/\(title.count)", url: "/series/\(title.lowercased().replacingOccurrences(of: " ", with: "-"))")
    }

    func sources() async throws -> [ExternalSourceInfo] { [ExternalSourceInfo(index: 0, name: "Fixture Source", lang: "en")] }
    func popular(source: Int, page: Int) async throws -> ExternalSeriesPage {
        ExternalSeriesPage(has_next: false, mangas: page == 1 ? Self.titles.map(series) : [])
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
        (0..<3).map { ExternalPage(index: $0, name: "", url: chapter.url + "/\($0)", image_url: "https://external.test/page/\($0)") }
    }
    /// A solid block: indigo for covers, a shade per page so turning pages is visible.
    func image(source: Int, page: ExternalPage) async throws -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 120, height: 180)).pngData { ctx in
            UIColor.systemIndigo.withAlphaComponent(1 - CGFloat(page.index) * 0.25).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 180))
        }
    }
}
#endif
