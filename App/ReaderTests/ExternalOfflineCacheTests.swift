@testable import Reader
import XCTest

final class ExternalOfflineCacheTests: XCTestCase {
    /// A package of its own per run, so saved pages from an earlier run can't answer.
    private let pkg = "eu.kanade.tachiyomi.extension.en.cachetest." + UUID().uuidString

    private func answer(memo: ExternalMemo? = nil, chapters: Int = 3) -> ExternalUpdate {
        ExternalUpdate(manga: ExternalSeries(title: "A", url: "/a", memo: memo), chapters: (1...chapters).map {
            ExternalChapter(name: "Chapter \($0)", url: "/a/\($0)", date_upload: 0, scanlator: "")
        })
    }

    private func save(_ update: ExternalUpdate, at seconds: TimeInterval) -> Bool {
        ExternalOfflineCache.saveIfChanged(update, pkg: pkg, source: 0, seriesURL: "/a", now: Date(timeIntervalSince1970: seconds))
    }

    func testTheSameAnswerAgainChangesNothingButCountsAsChecked() {
        XCTAssertNil(ExternalOfflineCache.stamp(pkg: pkg, source: 0, seriesURL: "/a"))
        XCTAssertTrue(save(answer(), at: 1000), "nothing was saved, so the first answer is a change")
        XCTAssertFalse(save(answer(), at: 2000))
        XCTAssertEqual(ExternalOfflineCache.stamp(pkg: pkg, source: 0, seriesURL: "/a")?.fetchedAt, Date(timeIntervalSince1970: 2000))
        XCTAssertEqual(ExternalOfflineCache.saved(pkg: pkg, source: 0, seriesURL: "/a")?.update.chapters.count, 3)
    }

    func testANewChapterIsAChange() {
        XCTAssertTrue(save(answer(), at: 1000))
        XCTAssertTrue(save(answer(chapters: 4), at: 2000))
        XCTAssertEqual(ExternalOfflineCache.saved(pkg: pkg, source: 0, seriesURL: "/a")?.update.chapters.count, 4)
    }

    /// The source wants its latest memo back, so a memo alone is worth saving.
    func testANewMemoIsAChange() {
        XCTAssertTrue(save(answer(memo: .str("token-1")), at: 1000))
        XCTAssertTrue(save(answer(memo: .str("token-2")), at: 2000))
        XCTAssertFalse(save(answer(memo: .str("token-2")), at: 3000))
    }

    func testTheDigestDoesNotDependOnTheMemoKeyOrder() {
        var forward: [String: ExternalMemo] = [:]
        var backward: [String: ExternalMemo] = [:]
        let keys = (0..<50).map { "key\($0)" }
        for key in keys { forward[key] = .str(key) }
        for key in keys.reversed() { backward[key] = .str(key) }
        XCTAssertEqual(ExternalOfflineCache.digest(of: answer(memo: .obj(forward))), ExternalOfflineCache.digest(of: answer(memo: .obj(backward))))
        XCTAssertNotEqual(ExternalOfflineCache.digest(of: answer()), ExternalOfflineCache.digest(of: answer(chapters: 2)))
    }
}
