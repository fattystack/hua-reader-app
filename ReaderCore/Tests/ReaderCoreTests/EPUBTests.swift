import Foundation
import Testing
@testable import ReaderCore

@Suite struct EPUBTests {
    static let container = Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
      <rootfiles>
        <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
      </rootfiles>
    </container>
    """.utf8)

    static let opf = Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
      <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="uid">urn:uuid:1</dc:identifier>
        <dc:title>Ashen Tide, Vol. 1</dc:title>
        <dc:creator>Mika Sato</dc:creator>
        <dc:language>en</dc:language>
        <meta name="cover" content="cover-img"/>
      </metadata>
      <manifest>
        <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
        <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
        <item id="cover" href="cover.xhtml" media-type="application/xhtml+xml"/>
        <item id="cover-img" href="images/cover.jpg" media-type="image/jpeg"/>
        <item id="c1" href="text/Chapter%201.xhtml" media-type="application/xhtml+xml"/>
        <item id="c2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>
        <item id="c3" href="text/ch3.xhtml" media-type="application/xhtml+xml"/>
        <item id="css" href="style.css" media-type="text/css"/>
      </manifest>
      <spine toc="ncx">
        <itemref idref="cover" linear="no"/>
        <itemref idref="c1"/>
        <itemref idref="c2"/>
        <itemref idref="c3"/>
        <itemref idref="css"/>
      </spine>
    </package>
    """.utf8)

    static let nav = Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
    <head><title>Contents</title></head>
    <body>
      <nav epub:type="landmarks"><ol><li><a href="cover.xhtml">Cover</a></li></ol></nav>
      <nav epub:type="toc"><ol>
        <li><a href="text/Chapter%201.xhtml">Chapter 1: <span>The Long Road</span></a>
          <ol><li><a href="text/Chapter%201.xhtml#part2">Part two</a></li></ol></li>
        <li><a href="text/ch3.xhtml">Chapter 3</a></li>
        <li><a href="https://example.test/">Website</a></li>
      </ol></nav>
    </body></html>
    """.utf8)

    static let ncx = Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
      <navMap>
        <navPoint id="n1" playOrder="1"><navLabel><text>One</text></navLabel><content src="text/Chapter 1.xhtml"/></navPoint>
        <navPoint id="n2" playOrder="2"><navLabel><text>Two</text></navLabel><content src="text/ch2.xhtml#top"/>
          <navPoint id="n3" playOrder="3"><navLabel><text>Two, part B</text></navLabel><content src="text/ch2.xhtml#b"/></navPoint>
        </navPoint>
      </navMap>
    </ncx>
    """.utf8)

    @Test func containerNamesThePackage() {
        #expect(EPUB.packagePath(container: Self.container) == "OEBPS/content.opf")
        #expect(EPUB.packagePath(container: Data("not xml".utf8)) == nil)
    }

    @Test func packageReadsMetadataManifestAndSpine() throws {
        let package = try EPUB.package(opf: Self.opf, at: "OEBPS/content.opf")
        #expect(package.title == "Ashen Tide, Vol. 1")
        #expect(package.author == "Mika Sato")
        #expect(package.language == "en")
        #expect(package.coverPath == "OEBPS/images/cover.jpg")
        #expect(package.navPath == "OEBPS/nav.xhtml")
        #expect(package.ncxPath == "OEBPS/toc.ncx")
        // The cover page is linear="no" and the stylesheet is not a document; neither is a chapter.
        #expect(package.spine.map(\.path) == ["OEBPS/text/Chapter 1.xhtml", "OEBPS/text/ch2.xhtml", "OEBPS/text/ch3.xhtml"])
        #expect(package.items["c1"]?.mediaType == "application/xhtml+xml")
    }

    @Test func coverFallsBackToTheCoverImageProperty() throws {
        let opf = Data("""
        <package xmlns="http://www.idpf.org/2007/opf"><metadata/>
        <manifest><item id="a" href="a.xhtml" media-type="application/xhtml+xml"/><item id="pic" href="c.png" media-type="image/png" properties="cover-image"/></manifest>
        <spine><itemref idref="a"/></spine></package>
        """.utf8)
        let package = try EPUB.package(opf: opf, at: "content.opf")
        #expect(package.coverPath == "c.png")
        #expect(package.title == "")
        #expect(package.spine.map(\.path) == ["a.xhtml"])
    }

    @Test func navigationDocumentGivesTheTOC() {
        let toc = EPUB.toc(nav: Self.nav, at: "OEBPS/nav.xhtml")
        #expect(toc == [
            EPUBTOCEntry(title: "Chapter 1: The Long Road", path: "OEBPS/text/Chapter 1.xhtml"),
            EPUBTOCEntry(title: "Part two", path: "OEBPS/text/Chapter 1.xhtml", fragment: "part2"),
            EPUBTOCEntry(title: "Chapter 3", path: "OEBPS/text/ch3.xhtml"),
        ])
    }

    @Test func ncxGivesTheTOCWhenThereIsNoNavigationDocument() {
        let toc = EPUB.toc(ncx: Self.ncx, at: "OEBPS/toc.ncx")
        #expect(toc.map(\.title) == ["One", "Two", "Two, part B"])
        #expect(toc.map(\.path) == ["OEBPS/text/Chapter 1.xhtml", "OEBPS/text/ch2.xhtml", "OEBPS/text/ch2.xhtml"])
        #expect(toc[1].fragment == "top")
    }

    @Test func chaptersFollowTheSpineAndTakeTheFirstTOCTitle() throws {
        let package = try EPUB.package(opf: Self.opf, at: "OEBPS/content.opf")
        let chapters = EPUB.chapters(package, toc: EPUB.toc(nav: Self.nav, at: "OEBPS/nav.xhtml"))
        #expect(chapters.map(\.title) == ["Chapter 1: The Long Road", nil, "Chapter 3"])
        #expect(chapters[1].displayTitle(index: 1) == "Section 2")
        #expect(chapters[0].displayTitle(index: 0) == "Chapter 1: The Long Road")
    }

    @Test func pathsResolveAgainstThePackageFolder() {
        #expect(EPUB.resolve("text/a.xhtml", relativeTo: "OEBPS/content.opf") == "OEBPS/text/a.xhtml")
        #expect(EPUB.resolve("../images/x.png", relativeTo: "OEBPS/text/a.xhtml") == "OEBPS/images/x.png")
        #expect(EPUB.resolve("./b.xhtml#frag", relativeTo: "a.xhtml") == "b.xhtml")
        #expect(EPUB.resolve("/root.xhtml", relativeTo: "OEBPS/content.opf") == "root.xhtml")
        #expect(EPUB.resolve("a%20b.xhtml?x=1", relativeTo: "content.opf") == "a b.xhtml")
        #expect(EPUB.normalize("../../etc/passwd") == "etc/passwd")
        #expect(EPUB.normalize("a//b/./c") == "a/b/c")
        #expect(EPUB.fragment(of: "a.xhtml#top") == "top")
        #expect(EPUB.fragment(of: "a.xhtml") == nil)
    }

    @Test func mimeTypes() {
        #expect(EPUB.mimeType(forPath: "OEBPS/text/a.XHTML") == "application/xhtml+xml")
        #expect(EPUB.mimeType(forPath: "style.css") == "text/css")
        #expect(EPUB.mimeType(forPath: "fonts/x.woff2") == "font/woff2")
        #expect(EPUB.mimeType(forPath: "blob") == "application/octet-stream")
        #expect(EPUB.isText(mimeType: "application/xhtml+xml"))
        #expect(!EPUB.isText(mimeType: "image/png"))
    }

    @Test func textLengthCountsBodyTextOnly() {
        let xhtml = Data("<html><head><title>Ignored title</title><style>p{}</style></head><body><h1>Hi</h1><p>One  two\n three.</p></body></html>".utf8)
        // Tags are dropped and runs of whitespace count once; a tag boundary itself adds nothing.
        #expect(EPUB.textLength(xhtml: xhtml) == 2 + "One two three.".count)
        #expect(EPUB.textLength(xhtml: Data("plain words here".utf8)) == 16)
    }

    @Test func archiveOpensAWholeBook() throws {
        let url = try Self.writeFixtureEPUB()
        defer { try? FileManager.default.removeItem(at: url) }
        let archive = try EPUBArchive(url: url)
        let book = try archive.book()
        #expect(book.package.title == "Ashen Tide, Vol. 1")
        #expect(book.chapters.map(\.path) == ["OEBPS/text/Chapter 1.xhtml", "OEBPS/text/ch2.xhtml", "OEBPS/text/ch3.xhtml"])
        #expect(book.chapters.map(\.title) == ["Chapter 1: The Long Road", nil, "Chapter 3"])
        #expect(book.chapters[0].characters > 0)
        #expect(archive.contains("OEBPS/images/cover.jpg"))
        #expect(archive.contains("OEBPS/text/Chapter%201.xhtml"))
        #expect(!archive.contains("OEBPS/missing.xhtml"))
        #expect(String(decoding: try archive.data(at: "OEBPS/style.css"), as: UTF8.self) == "p { color: red }")
        #expect(throws: EPUBError.missingEntry("nope")) { try archive.data(at: "nope") }
        #expect(throws: EPUBError.entryTooLarge("OEBPS/style.css")) { try archive.data(at: "OEBPS/style.css", limit: 4) }
    }

    @Test func notAnEPUB() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).epub")
        try Data("junk".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: EPUBError.unreadable) { try EPUBArchive(url: url) }
        let empty = try Self.writeEPUB(entries: [("mimetype", Data("application/epub+zip".utf8))])
        defer { try? FileManager.default.removeItem(at: empty) }
        #expect(throws: EPUBError.missingContainer) { try EPUBArchive(url: empty).book() }
    }

    /// A small EPUB 3 with a navigation document; the chapter file name has a space, which the OPF percent-encodes.
    static func writeFixtureEPUB() throws -> URL {
        func page(_ title: String, _ body: String) -> Data {
            Data("<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>\(title)</title></head><body><h1>\(title)</h1><p>\(body)</p></body></html>".utf8)
        }
        return try writeEPUB(entries: [
            ("mimetype", Data("application/epub+zip".utf8)),
            ("META-INF/container.xml", container),
            ("OEBPS/content.opf", opf),
            ("OEBPS/nav.xhtml", nav),
            ("OEBPS/toc.ncx", ncx),
            ("OEBPS/cover.xhtml", page("Cover", "")),
            ("OEBPS/images/cover.jpg", Data([0xFF, 0xD8, 0xFF, 0xD9])),
            ("OEBPS/text/Chapter 1.xhtml", page("Chapter 1", String(repeating: "The road was long. ", count: 40))),
            ("OEBPS/text/ch2.xhtml", page("Chapter 2", "Short.")),
            ("OEBPS/text/ch3.xhtml", page("Chapter 3", "The end.")),
            ("OEBPS/style.css", Data("p { color: red }".utf8)),
        ])
    }

    static func writeEPUB(entries: [(String, Data)]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).epub")
        try EPUBWriter.write(entries: entries.map { (path: $0.0, data: $0.1) }, to: url)
        return url
    }

    @Test func sampleBookOpens() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).epub")
        try EPUBWriter.writeSample(to: url, title: "Sample Novel", author: "Reader")
        defer { try? FileManager.default.removeItem(at: url) }
        let archive = try EPUBArchive(url: url)
        #expect(String(decoding: try archive.data(at: "mimetype"), as: UTF8.self) == EPUBWriter.mimetype)
        let book = try archive.book()
        #expect(book.package.title == "Sample Novel")
        #expect(book.chapters.map(\.title) == ["Chapter 1: The Harbour", "Chapter 2: The Long Road", "Chapter 3: Ashfall"])
        #expect(book.chapters[0].characters > 1_000)
        #expect(book.chapters[2].characters < 100)
    }
}
