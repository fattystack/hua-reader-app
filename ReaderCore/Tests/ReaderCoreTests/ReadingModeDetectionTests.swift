import Foundation
import Testing
import ZIPFoundation
@testable import ReaderCore

@Suite struct ReadingModeDetectionTests {
    private let square = Array(repeating: PixelSize(width: 1000, height: 1500), count: 5)
    private let strips = Array(repeating: PixelSize(width: 800, height: 4000), count: 5)

    private func detect(genres: [String] = [], language: String? = nil, declared: ReadingMode? = nil,
                        pages: [PixelSize] = [], fallback: ReadingMode = .ltr) -> DetectedReadingMode {
        ReadingMode.detected(
            hints: SeriesReadingHints(declared: declared, genres: genres, language: language), pages: pages, fallback: fallback
        )
    }

    @Test func aStatedVerticalModeWinsOverEverything() {
        #expect(detect(genres: ["Shounen"], declared: .verticalPaged, pages: strips)
            == DetectedReadingMode(mode: .verticalPaged, reason: .declared))
        #expect(detect(declared: .vertical, pages: square) == DetectedReadingMode(mode: .vertical, reason: .declared))
    }

    @Test func aStatedPagedDirectionGivesWayOnlyToStrips() {
        // Komga turns ComicInfo's <Manga>No</Manga> into left to right, webtoons included.
        #expect(detect(declared: .ltr, pages: strips) == DetectedReadingMode(mode: .vertical, reason: .tallPages))
        #expect(detect(genres: ["Manhwa"], language: "ko", declared: .rtl, pages: square)
            == DetectedReadingMode(mode: .rtl, reason: .declared))
        #expect(detect(genres: ["Manhwa"], declared: .rtl) == DetectedReadingMode(mode: .rtl, reason: .declared))
    }

    @Test func tallStripsWinOverGenres() {
        #expect(detect(genres: ["Shounen"], pages: strips) == DetectedReadingMode(mode: .vertical, reason: .tallPages))
    }

    @Test func genresWinOverPagedShapesAndLanguage() {
        // Webtoon sources often cut their strips into page-sized pieces.
        #expect(detect(genres: ["Action", "Manhwa"], language: "ja", pages: square)
            == DetectedReadingMode(mode: .vertical, reason: .genre("Manhwa")))
        #expect(detect(genres: ["Seinen"], pages: square).mode == .rtl)
        #expect(detect(genres: ["Superhero"], pages: square, fallback: .rtl).mode == .ltr)
    }

    @Test(arguments: [
        ("Manhwa", SeriesStyle.webtoon), ("Manhua", .webtoon), ("Webtoon", .webtoon), ("Long Strip", .webtoon),
        ("long-strip", .webtoon), ("Korean Webtoon", .webtoon), ("웹툰", .webtoon), ("韩漫", .webtoon),
        ("Manga", .manga), ("Shounen", .manga), ("Shōnen", .manga), ("SHOJO", .manga), ("Josei", .manga),
        ("4-Koma", .manga), ("Doujinshi", .manga), ("Comic", .comic), ("Comics", .comic), ("Superheroes", .comic),
    ])
    func genreNamesAStyle(genre: String, style: SeriesStyle) {
        #expect(SeriesStyle.from(genres: [genre])?.style == style)
    }

    @Test(arguments: ["Action", "Isekai", "Western", "Web Comic", "Full Color", "Romance", "", "  "])
    func genreNamesNoStyle(genre: String) {
        #expect(SeriesStyle.from(genres: [genre]) == nil)
    }

    @Test func aStripBeatsMangaAndMangaBeatsComic() {
        #expect(SeriesStyle.from(genres: ["Shounen", "Manhwa"])?.style == .webtoon)
        #expect(SeriesStyle.from(genres: ["Comic", "Manga"])?.style == .manga)
        #expect(SeriesStyle.from(genres: ["Comic", "Manga"])?.genre == "Manga")
    }

    @Test func languageIsTheLastHint() {
        #expect(detect(language: "ko") == DetectedReadingMode(mode: .vertical, reason: .language("ko")))
        #expect(detect(language: "ko", pages: [square[0]]).mode == .vertical)
        // Korean sites carry translated manga too: three paged pages in, the language no longer names a strip.
        #expect(detect(language: "ko", pages: square, fallback: .ltr) == DetectedReadingMode(mode: .ltr, reason: .fallback))
        #expect(detect(language: "ja-JP").mode == .rtl)
        #expect(detect(language: "ja", pages: square).mode == .rtl)
        // Chinese sites carry translated manga as often as manhua, and "all" is a package of every language.
        for code in ["zh", "zh-Hans", "en", "all", ""] {
            #expect(detect(language: code, fallback: .ltr) == DetectedReadingMode(mode: .ltr, reason: .fallback))
        }
    }

    @Test func noHintsKeepsThePageShapeGuess() {
        #expect(detect(pages: [], fallback: .rtl) == DetectedReadingMode(mode: .rtl, reason: .fallback))
        #expect(detect(pages: square, fallback: .ltr).mode == .ltr)
        #expect(detect(pages: strips, fallback: .ltr).mode == .vertical)
    }

    @Test func explanations() {
        #expect(DetectedReadingMode(mode: .vertical, reason: .genre("Manhwa")).explanation
            == "Picked automatically: the series is tagged Manhwa.")
        #expect(DetectedReadingMode(mode: .vertical, reason: .language("ko")).explanation
            == "Picked automatically: the series is in Korean.")
        #expect(DetectedReadingMode(mode: .vertical, reason: .tallPages).explanation
            == "Picked automatically: the pages are long strips.")
        #expect(DetectedReadingMode(mode: .rtl, reason: .fallback).explanation == nil)
    }

    @Test func newImportsUseHintsUnlessADefaultIsSet() {
        let manhwa = SeriesReadingHints(genres: ["Manhwa"])
        #expect(ReadingMode.forNewImport(preference: nil, pages: square, hints: manhwa) == .vertical)
        #expect(ReadingMode.forNewImport(preference: "auto", pages: square, hints: manhwa) == .vertical)
        #expect(ReadingMode.forNewImport(preference: "ltr", pages: square, hints: manhwa) == .ltr)
        #expect(ReadingMode.forNewImport(preference: nil, pages: square) == .rtl)
    }

    @Test func genreListsSplitOnCommas() {
        #expect(SeriesReadingHints.genres(from: " Manhwa, Action ,,Fantasy ") == ["Manhwa", "Action", "Fantasy"])
        #expect(SeriesReadingHints.genres(from: "").isEmpty)
    }

    // MARK: Komga

    @Test func komgaReadingDirectionAndLanguage() throws {
        func series(_ metadata: String) throws -> KomgaSeries {
            try JSONDecoder().decode(KomgaSeries.self, from: Data(#"{"id":"s","name":"n","booksCount":1,"metadata":\#(metadata)}"#.utf8))
        }
        let webtoon = try series(#"{"readingDirection":"WEBTOON","language":"ko","genres":["Action"],"tags":["Long Strip"]}"#)
        #expect(webtoon.readingHints == SeriesReadingHints(declared: .vertical, genres: ["Action", "Long Strip"], language: "ko"))
        #expect(try series(#"{"readingDirection":"RIGHT_TO_LEFT"}"#).readingHints.declared == .rtl)
        #expect(try series(#"{"readingDirection":"LEFT_TO_RIGHT"}"#).readingHints.declared == .ltr)
        #expect(try series(#"{"readingDirection":"VERTICAL"}"#).readingHints.declared == .verticalPaged)
        let unset = try series(#"{"readingDirection":"","language":""}"#).readingHints
        #expect(unset.declared == nil)
        #expect(unset.language == nil)
        #expect(KomgaSeries(id: "s", name: "bare", booksCount: 0).readingHints.isEmpty)
    }

    // MARK: ComicInfo.xml

    @Test func comicInfoMangaFieldAndGenres() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <ComicInfo xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
          <Title>One</Title>
          <Manga>YesAndRightToLeft</Manga>
          <Genre>Action, Shounen</Genre>
          <Tags>Long Strip</Tags>
          <LanguageISO>ja</LanguageISO>
        </ComicInfo>
        """
        let hints = ComicInfo.hints(from: Data(xml.utf8))
        #expect(hints == SeriesReadingHints(declared: .rtl, genres: ["Action", "Shounen", "Long Strip"], language: "ja"))
    }

    @Test func comicInfoYesIsOnlyAGenre() {
        let hints = ComicInfo.hints(from: Data("<ComicInfo><Manga>Yes</Manga></ComicInfo>".utf8))
        #expect(hints == SeriesReadingHints(genres: ["Manga"]))
        #expect(ComicInfo.hints(from: Data("<ComicInfo><Manga>No</Manga></ComicInfo>".utf8)).isEmpty)
    }

    @Test func comicInfoIgnoresOtherAndBrokenDocuments() {
        #expect(ComicInfo.hints(from: Data("<feed><Genre>Manhwa</Genre></feed>".utf8)).isEmpty)
        // Truncated: whatever the parser kept, it must not crash or state a direction it never closed.
        #expect(ComicInfo.hints(from: Data("<ComicInfo><Genre>Manhwa".utf8)).declared == nil)
        #expect(ComicInfo.hints(from: Data("not xml at all".utf8)).isEmpty)
        #expect(ComicInfo.hints(from: Data()).isEmpty)
    }

    @Test func comicInfoInsideAnArchive() throws {
        let url = try archive([
            ("Book/p1.jpg", Data([0xFF, 0xD8, 0xFF])),
            ("Book/Extras/ComicInfo.xml", Data("<ComicInfo><Genre>Comic</Genre></ComicInfo>".utf8)),
            ("ComicInfo.xml", Data("<ComicInfo><Genre>Manhwa</Genre></ComicInfo>".utf8)),
            ("__MACOSX/ComicInfo.xml", Data("<ComicInfo><Genre>Seinen</Genre></ComicInfo>".utf8)),
        ])
        // The one nearest the root.
        #expect(ComicInfo.hints(inArchiveAt: url).genres == ["Manhwa"])
    }

    @Test func comicInfoTooLargeOrMissingGivesNoHints() throws {
        let padding = String(repeating: " ", count: Int(ComicInfo.maxBytes))
        let large = try archive([("ComicInfo.xml", Data("<ComicInfo><Genre>Manhwa</Genre>\(padding)</ComicInfo>".utf8))])
        #expect(ComicInfo.hints(inArchiveAt: large).isEmpty)
        let none = try archive([("p1.jpg", Data([0xFF, 0xD8, 0xFF]))])
        #expect(ComicInfo.hints(inArchiveAt: none).isEmpty)
        #expect(ComicInfo.hints(inArchiveAt: none.deletingLastPathComponent().appendingPathComponent("missing.cbz")).isEmpty)
    }

    private func archive(_ entries: [(String, Data)]) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("comicinfo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("book.cbz")
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in entries {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { position, size in
                let start = Int(position)
                guard start < data.count else { return Data() }
                return data.subdata(in: start..<min(start + size, data.count))
            }
        }
        return url
    }
}
