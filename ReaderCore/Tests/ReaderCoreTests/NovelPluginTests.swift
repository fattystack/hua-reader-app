import Foundation
import Testing
@testable import ReaderCore

@Suite struct NovelPluginTests {
    /// The shape of LNReader's plugins.min.json, with the oddities real lists carry.
    static let list = Data(#"""
    [
      {"id":"royalroad","name":"Royal Road","site":"https://www.royalroad.com/","lang":"English","version":"2.2.1",
       "url":"https://raw.githubusercontent.com/lnreader/lnreader-plugins/plugins/v3.0.0/.js/src/plugins/english/royalroad.js",
       "iconUrl":"https://raw.githubusercontent.com/lnreader/lnreader-plugins/plugins/v3.0.0/public/static/src/en/royalroad/icon.png"},
      {"id":"arnovel","name":"ArNovel","site":"https://ar-no.com/","lang":"‎العربية","version":"2.3.0",
       "url":"https://raw.githubusercontent.com/lnreader/lnreader-plugins/plugins/v3.0.0/.js/src/plugins/arabic/ArNovel[madara].js",
       "iconUrl":"","customCSS":"https://x.test/a.css"},
      {"id":"../escape","name":"Bad","url":"https://x.test/a.js"},
      {"id":"noscheme","name":"No scheme","url":"file:///etc/passwd"},
      {"id":"nameless","url":"https://x.test/b.js"},
      "not an object",
      {"id":"royalroad","name":"Royal Road","site":"https://www.royalroad.com/","lang":"English","version":"2.3.0",
       "url":"https://raw.githubusercontent.com/lnreader/lnreader-plugins/plugins/v3.0.0/.js/src/plugins/english/royalroad.js","iconUrl":""}
    ]
    """#.utf8)

    @Test func parsesTheListAndSkipsWhatItCannotUse() throws {
        let items = try NovelPluginRepo.parse(Self.list)
        #expect(items.map(\.id) == ["royalroad", "arnovel"])
        // A later entry with the same id replaces the earlier one, in place.
        #expect(items[0].version == "2.3.0")
        #expect(items[1].language == "العربية")
        #expect(items[1].codeURL?.absoluteString.hasSuffix("ArNovel%5Bmadara%5D.js") == true)
        #expect(items[1].iconURL == nil)
        #expect(NovelPluginRepo.languages(items) == ["English", "العربية"])
    }

    @Test func listsThatAreNotPluginRepositories() {
        #expect(throws: ExternalRepoError.notARepo) { try NovelPluginRepo.parse(Data("{\"meta\":{}}".utf8)) }
        #expect(throws: ExternalRepoError.notARepo) { try NovelPluginRepo.parse(Data("[]".utf8)) }
        #expect(throws: ExternalRepoError.notARepo) { try NovelPluginRepo.parse(Data("[{\"name\":\"x\",\"pkg\":\"eu.kanade\",\"apk\":\"a.apk\"}]".utf8)) }
        #expect(throws: ExternalRepoError.notARepo) { try NovelPluginRepo.parse(Data("<html>".utf8)) }
        // A Mihon index is not mistaken for a plugin list, and the reverse.
        #expect(throws: ExternalRepoError.notARepo) { try ExternalRepoParser.legacySources(from: Self.list) }
    }

    @Test func pluginIDsAreSafeFolderNames() {
        for good in ["royalroad", "FWN.com", "anf.net", "novel_updates", "lnmtl-1", "Novel Hall"] {
            #expect(NovelPluginRepo.isValidID(good), "\(good)")
        }
        for bad in ["", ".", "..", "../x", "a/b", "a\\b", ".hidden", " lead", "trail ", "é", String(repeating: "a", count: 65)] {
            #expect(!NovelPluginRepo.isValidID(bad), "\(bad)")
        }
    }

    @Test func versions() {
        #expect(NovelPluginRepo.isNewer("2.3.0", than: "2.2.9"))
        #expect(NovelPluginRepo.isNewer("2.10.0", than: "2.9.9"))
        #expect(NovelPluginRepo.isNewer("1.0.1", than: "1.0"))
        #expect(!NovelPluginRepo.isNewer("1.0", than: "1.0.0"))
        #expect(!NovelPluginRepo.isNewer("1.0.0", than: "1.0.1"))
        #expect(NovelPluginRepo.isNewer("1.0.0-b2", than: "1.0.0-b10") == false)
        #expect(NovelPluginItem(id: "a", name: "A", site: "", lang: "", version: "2.0.0", url: "", iconUrl: "").isUpdate(over: "1.9.0"))
    }

    @Test func webLinks() {
        #expect(NovelPluginRepo.webURL("https://a.test/x y.js")?.absoluteString == "https://a.test/x%20y.js")
        #expect(NovelPluginRepo.webURL("http://a.test/") != nil)
        #expect(NovelPluginRepo.webURL("ftp://a.test/") == nil)
        #expect(NovelPluginRepo.webURL("javascript:alert(1)") == nil)
        #expect(NovelPluginRepo.webURL("") == nil)
        #expect(NovelPluginRepo.name(for: URL(string: "https://raw.githubusercontent.com/LNReader/lnreader-plugins/plugins/v3.0.0/.dist/plugins.min.json")!) == "LNReader plugins")
        #expect(NovelPluginRepo.name(for: URL(string: "https://my.host/plugins.json")!) == "my.host")
    }

    @Test func runtimeRepliesDecode() throws {
        let novels = try NovelPluginReply.decode([NovelPluginNovel].self, from: #"{"ok":[{"name":"A","path":"n/a","cover":null},{"name":"B","path":"n/b","cover":"https://c/b.jpg"}]}"#)
        #expect(novels == [NovelPluginNovel(name: "A", path: "n/a"), NovelPluginNovel(name: "B", path: "n/b", cover: "https://c/b.jpg")])
        let detail = try NovelPluginReply.decode(NovelPluginDetail.self, from: #"""
        {"ok":{"name":"N","path":"n","cover":null,"author":"Ann","artist":null,"summary":"S","genres":"Action, Drama ,","status":"On Hiatus",
        "totalPages":3,"chapters":[{"name":"C1","path":"c/1","chapterNumber":1,"releaseTime":null,"page":"1"}]}}
        """#)
        #expect(detail.genreList == ["Action", "Drama"])
        #expect(detail.statusText == "On hiatus")
        #expect(detail.chapterPages == 3)
        #expect(detail.chapters.first?.chapterNumber == 1)
        #expect(throws: NovelPluginError.source("Captcha error, please open in webview")) {
            try NovelPluginReply.decode(String.self, from: #"{"error":"Captcha error, please open in webview"}"#)
        }
        #expect(throws: NovelPluginError.badReply) { try NovelPluginReply.decode(String.self, from: "nonsense") }
        #expect(try NovelPluginReply.decode(String.self, from: #"{"ok":"<p>Hi</p>"}"#) == "<p>Hi</p>")
    }

    @Test func detailEdgeCases() {
        var detail = NovelPluginDetail(name: "N", path: "n", status: "Unknown", totalPages: 99_999, chapters: [])
        #expect(detail.statusText == nil)
        #expect(detail.chapterPages == NovelPluginDetail.maxChapterPages)
        detail.totalPages = nil
        #expect(detail.chapterPages == 1)
        detail.totalPages = -4
        #expect(detail.chapterPages == 1)
    }

    @Test func chapterPages() {
        let fragment = NovelPluginChapterPage.html(title: "Ch <1> & more", body: "<p>Hello</p>")
        #expect(fragment.contains("<title>Ch &lt;1&gt; &amp; more</title>"))
        #expect(fragment.contains("<body><p>Hello</p></body>"))
        let document = NovelPluginChapterPage.html(title: "T", body: "<html><head><script>x()</script></head><BODY class=\"a\"><p>Inside</p></body></html>")
        #expect(document.contains("<body><p>Inside</p></body>"))
        #expect(!document.contains("script"))
    }

    @Test func chapterPagesDropTheSiteNotice() {
        let notice = "If you find any errors ( Ads popup, ads redirect, broken links, non-standard content, etc.. ), Please let us know &lt;<a href=\"/report\">report chapter</a>&gt; so we can fix it as soon as possible."
        let page = NovelPluginChapterPage.html(title: "T", body: "<p>The end.</p><div class=\"n\"><p><i>\(notice)</i></p></div><p>Last line.</p>")
        #expect(page.contains("<body><p>The end.</p><p>Last line.</p></body>"))
        let inline = NovelPluginChapterPage.html(title: "T", body: "<p>Kept. \(notice.replacingOccurrences(of: "If", with: "if"))</p>")
        #expect(inline.contains("<body><p>Kept. </p></body>"))
        let story = NovelPluginChapterPage.html(title: "T", body: "<p>If you find any errors, tell her.</p><p>She did, as soon as possible.</p>")
        #expect(story.contains("tell her.</p><p>She did"))
        let line = "<p>\"If you find any errors, fix them as soon as possible,\" she said.</p>"
        #expect(NovelPluginChapterPage.html(title: "T", body: line).contains(line))
        let bold = NovelPluginChapterPage.html(title: "T", body: "<p><strong>If you find any errors</strong> let us know as soon as possible.</p>")
        #expect(bold.contains("<strong>If you find any errors</strong>"))
    }

    @Test func backupKeepsTheRepositoryKind() throws {
        let repo = BackupExternalRepo(url: "https://x.test/plugins.min.json", name: "N", website: "", fingerprint: "", addedAt: Date(timeIntervalSince1970: 0), kind: "lnreader")
        let decoded = try JSONDecoder().decode(BackupExternalRepo.self, from: try JSONEncoder().encode(repo))
        #expect(decoded.kind == "lnreader")
        let old = try JSONDecoder().decode(BackupExternalRepo.self, from: Data(#"{"url":"u","name":"n","website":"","fingerprint":"","addedAt":0}"#.utf8))
        #expect(old.kind == nil)
    }
}
