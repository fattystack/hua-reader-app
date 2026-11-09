import Compression
import Foundation
import Testing
@testable import ReaderCore

@Suite struct ExternalRepoTests {
    // MARK: tiny encoder for fixtures

    static func varint(_ value: UInt64) -> [UInt8] {
        var v = value, out: [UInt8] = []
        repeat { out.append(UInt8(v & 0x7f) | (v > 0x7f ? 0x80 : 0)); v >>= 7 } while v > 0
        return out
    }
    static func str(_ field: Int, _ text: String) -> [UInt8] { msg(field, Array(text.utf8)) }
    static func msg(_ field: Int, _ body: [UInt8]) -> [UInt8] { varint(UInt64(field << 3 | 2)) + varint(UInt64(body.count)) + body }
    static func num(_ field: Int, _ value: UInt64) -> [UInt8] { varint(UInt64(field << 3)) + varint(value) }

    static func gzip(_ raw: [UInt8]) -> Data {
        var packed = [UInt8](repeating: 0, count: raw.count + 1024)
        let n = compression_encode_buffer(&packed, packed.count, raw, raw.count, nil, COMPRESSION_ZLIB)
        let size = UInt32(raw.count)
        let trailer = [0, 0, 0, 0] + (0..<4).map { UInt8(truncatingIfNeeded: size >> UInt32(8 * $0)) }
        return Data([0x1f, 0x8b, 8, 8, 0, 0, 0, 0, 0, 3] + Array("n.pb".utf8) + [0] + packed.prefix(n) + trailer)
    }

    static func source(_ name: String, _ lang: String) -> [UInt8] { msg(8, num(1, 7) + str(2, name) + str(3, lang)) }
    static func ext(_ name: String, _ pkg: String, nsfw: UInt64, langs: [String]) -> [UInt8] {
        msg(1, str(1, name) + str(2, pkg) + num(5, 12) + str(6, "1.4.12") + num(7, nsfw)
            + langs.enumerated().flatMap { Array(source("\(name) \($0.offset)", $0.element).dropFirst(0)) }
            + num(9, 5) + [0x0d, 1, 2, 3, 4])  // unknown varint and fixed32 fields are skipped
    }
    static let index = gzip(
        str(1, "Fixture Repo") + msg(4, str(1, "https://fixture.test")) + str(3, "abcd")
            + msg(101, ext("Sample Source A", "fixture.a", nsfw: 1, langs: ["en"])
                + ext("Sample Source B", "fixture.b", nsfw: 3, langs: ["en", "fr"]))
    )
    static let repoJSON = Data(#"{"index_v2":"index.pb","meta":{"name":"Fixture Repo","website":"https://fixture.test","signingKeyFingerprint":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"}}"#.utf8)
    static let legacy = Data(#"[{"name":"Sample Source A","pkg":"fixture.a","lang":"en","code":3,"version":"1.2","nsfw":0,"sources":[{"name":"S","lang":"en"}]},{"name":"Sample Source B","pkg":"fixture.b","lang":"all","code":1,"version":"1.0","nsfw":1,"sources":[]}]"#.utf8)

    static func fetcher(_ files: [String: Data]) -> ExternalRepoParser.Fetch {
        { url in
            guard let data = files[url.lastPathComponent] else { throw URLError(.fileDoesNotExist) }
            return data
        }
    }
    static let root = URL(string: "https://fixture.test/repo/repo.json")!

    // MARK: tests

    @Test func repoJSONParses() throws {
        let m = try ExternalRepoParser.manifest(from: Self.repoJSON, at: Self.root)
        #expect(m.name == "Fixture Repo")
        #expect(m.index?.absoluteString == "https://fixture.test/repo/index.pb")
        #expect(m.fingerprint.count == 64)
        #expect(throws: ExternalRepoError.notARepo) { try ExternalRepoParser.manifest(from: Data("<html>".utf8), at: Self.root) }
    }

    @Test func protobufIndexLoadsFromRepoJSON() async throws {
        let repo = try await ExternalRepoParser.load(from: Self.root, fetch: Self.fetcher(["repo.json": Self.repoJSON, "index.pb": Self.index]))
        #expect(repo.name == "Fixture Repo")
        #expect(repo.website == "https://fixture.test")
        #expect(repo.sources.map(\.packageName) == ["fixture.a", "fixture.b"])
        #expect(repo.sources[0].versionName == "1.4.12" && repo.sources[0].versionCode == 12)
        #expect(repo.sources[1].languages == ["en", "fr"] && repo.sources[1].languageLabel == "MULTI")
        #expect(repo.sources[0].languageLabel == "EN")
        #expect(repo.sources[1].shortLanguage == "Multi" && repo.sources[0].shortLanguage == "EN")
    }

    @Test func protobufIndexListsEachSourceWithItsID() throws {
        let list = try ExternalRepoParser.parseExtensionList(Data(Self.ext("Sample Source B", "fixture.b", nsfw: 1, langs: ["en", "fr"])))
        #expect(list[0].entries == [
            ExternalSourceEntry(id: 7, name: "Sample Source B 0", lang: "en"),
            ExternalSourceEntry(id: 7, name: "Sample Source B 1", lang: "fr"),
        ])
    }

    @Test func minJSONListsEachSourceWithItsID() throws {
        let json = Data(#"[{"name":"Tachiyomi: A","pkg":"p.a","lang":"all","code":1,"version":"1","nsfw":0,"sources":[{"name":"A","lang":"en","id":"6247824327199706550"},{"name":"A","lang":"fr","id":12},{"name":"A","lang":"de"},{"lang":"es"}]}]"#.utf8)
        let sources = try ExternalRepoParser.legacySources(from: json)
        #expect(sources[0].entries == [
            ExternalSourceEntry(id: 6_247_824_327_199_706_550, name: "A", lang: "en"),
            ExternalSourceEntry(id: 12, name: "A", lang: "fr"),
            ExternalSourceEntry(id: nil, name: "A", lang: "de"),
        ], "a source without a name is left out")
        #expect(sources[0].sourceCount == 4)
    }

    @Test func directIndexLinkWorksAndUsesIndexSigningKey() async throws {
        let url = URL(string: "https://fixture.test/index.pb")!
        let repo = try await ExternalRepoParser.load(from: url, fetch: Self.fetcher(["index.pb": Self.index]))
        #expect(repo.name == "Fixture Repo" && repo.fingerprint == "abcd" && repo.website == "https://fixture.test")
    }

    @Test func listLinkIsFollowed() async throws {
        let list = Self.gzip(Self.ext("Sample Source A", "fixture.a", nsfw: 1, langs: ["en"]))
        let index = Self.gzip(Self.str(1, "Linked") + Self.str(102, "list.pb"))
        let repo = try await ExternalRepoParser.load(from: URL(string: "https://fixture.test/index.pb")!, fetch: Self.fetcher(["index.pb": index, "list.pb": list]))
        #expect(repo.sources.count == 1)
    }

    @Test func missingIndexFallsBackToMinJSON() async throws {
        let manifest = Data(#"{"meta":{"name":"Old Fixture"}}"#.utf8)
        let repo = try await ExternalRepoParser.load(from: Self.root, fetch: Self.fetcher(["repo.json": manifest, "index.min.json": Self.legacy]))
        #expect(repo.name == "Old Fixture")
        #expect(repo.sources.map(\.versionName) == ["1.2", "1.0"])
        #expect(repo.sources[1].languages == ["all"] && repo.sources[1].nsfw)
    }

    @Test func outdatedStubIsUnsupported() async {
        let stub = Data(#"[{"name":"Fixture app is outdated","pkg":"x","lang":"en","code":1,"version":"1","nsfw":0,"sources":[]}]"#.utf8)
        await #expect(throws: ExternalRepoError.unsupported) {
            try await ExternalRepoParser.load(from: URL(string: "https://fixture.test/index.min.json")!, fetch: Self.fetcher(["index.min.json": stub]))
        }
    }

    @Test func errorsAreClassified() async {
        await #expect(throws: ExternalRepoError.notReachable) { try await ExternalRepoParser.load(from: Self.root, fetch: Self.fetcher([:])) }
        await #expect(throws: ExternalRepoError.notARepo) { try await ExternalRepoParser.load(from: Self.root, fetch: Self.fetcher(["repo.json": Data("hello".utf8)])) }
        await #expect(throws: ExternalRepoError.unsupported) {
            try await ExternalRepoParser.load(from: Self.root, fetch: Self.fetcher(["repo.json": Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10])]))
        }
    }

    @Test func nsfwFiltering() async throws {
        let repo = try await ExternalRepoParser.load(from: Self.root, fetch: Self.fetcher(["repo.json": Self.repoJSON, "index.pb": Self.index]))
        #expect(repo.sourceCount(includeNSFW: true) == 3)
        #expect(repo.sourceCount(includeNSFW: false) == 1)
        #expect(repo.languages(includeNSFW: true) == ["en", "fr"])
        #expect(repo.languages(includeNSFW: false) == ["en"])
    }

    @Test func contentRatingSplitsAdultFromMixed() throws {
        let list = try ExternalRepoParser.parseExtensionList(Data(
            Self.ext("Safe", "p.safe", nsfw: 1, langs: ["en"]) + Self.ext("Mixed", "p.mixed", nsfw: 2, langs: ["en"]) + Self.ext("Adult", "p.adult", nsfw: 3, langs: ["en"])
        ))
        #expect(list.map(\.nsfw) == [false, false, true])
        #expect(list.map(\.mixedContent) == [false, true, false])
        #expect(list.map(\.adultTag) == [nil, "Some 18+", "18+"])
        let repo = ExternalRepo(url: Self.root, name: "", website: "", fingerprint: "", sources: list)
        #expect(repo.visible(includeNSFW: false).map(\.name) == ["Safe", "Mixed"])
    }

    @Test func extensionLanguagesCollapseToTheBigOnes() {
        #expect(ExtensionLanguage.of(["en"]) == .english)
        #expect(ExtensionLanguage.of(["ja"]) == .japanese)
        #expect(ExtensionLanguage.of(["zh-Hant"]) == .chinese && ExtensionLanguage.of(["zh"]) == .chinese)
        #expect(ExtensionLanguage.of(["ko"]) == .korean)
        #expect(ExtensionLanguage.of(["es-419"]) == .spanish)
        #expect(ExtensionLanguage.of(["all"]) == .multi && ExtensionLanguage.of(["en", "fr"]) == .multi)
        #expect(ExtensionLanguage.of(["ar"]) == nil && ExtensionLanguage.of([]) == nil)
        #expect(ExtensionLanguage.shortLabel(["all"]) == "Multi")
        #expect(ExtensionLanguage.shortLabel(["ja"]) == "JP")
        #expect(ExtensionLanguage.shortLabel(["fr"]) == "FR")
    }

    @Test func repositorySectionsListMultiThenEnglishThenTheRest() {
        let sources = [("Zeta", ["en"]), ("Alpha", ["en"]), ("Arab", ["ar"]), ("Kor", ["ko"]), ("Both", ["en", "es"]), ("All", ["all"]),
                       ("Fr", ["fr"]), ("Jp", ["ja"]), ("Hant", ["zh-Hant"]), ("Es", ["es-419"]), ("None", [])].enumerated().map {
            ExternalSource(name: $0.element.0, packageName: "p\($0.offset)", languages: $0.element.1, versionCode: 1, versionName: "1", nsfw: false, sourceCount: 1)
        }
        let sections = ExtensionLanguage.sections(sources, locale: Locale(identifier: "en_US"))
        #expect(sections.map(\.title) == ["Multi", "English", "Japanese", "Chinese", "Korean", "Spanish", "Arabic", "French", "Other"])
        #expect(sections[0].sources.map(\.name) == ["All", "Both"])
        #expect(sections[1].sources.map(\.name) == ["Alpha", "Zeta"])
        #expect(ExtensionLanguage.sectionKey(["pt-BR"]) == "pt")
        #expect(ExtensionLanguage.sectionKey(["", "fr"]) == "fr", "blank codes are skipped, as in of(_:)")
    }

    @Test func protobufApkURLIsRead() throws {
        let link = "https://fixture.test/releases/fixture.a.apk"
        let list = try ExternalRepoParser.parseExtensionList(Data(Self.msg(1, Self.str(1, "A") + Self.str(2, "fixture.a") + Self.msg(3, Self.str(1, link) + Self.str(2, "icon.png")))))
        #expect(list.first?.apk == link)
        #expect(list.first?.apkURL(repoIndex: URL(string: "https://fixture.test/repo/index.pb")!)?.absoluteString == link)
    }

    @Test func protobufIconURLIsRead() throws {
        let link = "https://cdn.test/src/en/foo/res/mipmap-xhdpi/ic_launcher.png"
        let list = try ExternalRepoParser.parseExtensionList(Data(Self.msg(1, Self.str(1, "A") + Self.str(2, "fixture.a") + Self.msg(3, Self.str(1, "a.apk") + Self.str(2, link)))
            + Self.msg(1, Self.str(1, "B") + Self.str(2, "fixture.b"))))
        let index = URL(string: "https://fixture.test/repo/index.pb")!
        #expect(list[0].icon == link && list[0].iconLink(repoIndex: index).absoluteString == link)
        #expect(list[1].icon.isEmpty && list[1].iconLink(repoIndex: index).absoluteString == "https://fixture.test/repo/icon/fixture.b.png")
    }

    @Test func apkIconPrefersDensestLauncher() {
        func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }
        var zip: [UInt8] = [], central: [UInt8] = []
        for (name, body) in [("res/mipmap-xxhdpi/ic_launcher.png", "big"), ("res/mipmap-mdpi/ic_launcher.png", "small"), ("res/mipmap-anydpi/ic_launcher.png", "x")] {
            let n = Array(name.utf8), data = Array(body.utf8)
            central += [0x50, 0x4b, 1, 2] + le(20, 2) + le(20, 2) + le(0, 2) + le(0, 2) + le(0, 4) + le(0, 4) + le(data.count, 4) + le(data.count, 4)
                + le(n.count, 2) + le(0, 2) + le(0, 2) + le(0, 2) + le(0, 2) + le(0, 4) + le(zip.count, 4) + n
            zip += [0x50, 0x4b, 3, 4] + le(20, 2) + le(0, 2) + le(0, 2) + le(0, 4) + le(0, 4) + le(data.count, 4) + le(data.count, 4)
                + le(n.count, 2) + le(0, 2) + n + data
        }
        let eocd: [UInt8] = [0x50, 0x4b, 5, 6] + le(0, 4) + le(3, 2) + le(3, 2) + le(central.count, 4) + le(zip.count, 4) + le(0, 2)
        #expect(APKIcon.extract(from: Data(zip + central + eocd)).map { String(decoding: $0, as: UTF8.self) } == "big")
        #expect(APKIcon.extract(from: Data("not a zip, not a zip, not a zip".utf8)) == nil)
    }

    @Test func fingerprintIsShortened() {
        let hex = String(repeating: "0123456789abcdef", count: 4)
        #expect(ExternalRepo.shortFingerprint(hex) == "0123 4567 89ab cdef … cdef")
        #expect(ExternalRepo.shortFingerprint("abcd") == "abcd")
    }

    @Test func backupKeepsRepos() throws {
        let repo = BackupExternalRepo(url: "https://fixture.test/repo.json", name: "Fixture Repo", website: "", fingerprint: "ab", addedAt: Date(timeIntervalSince1970: 5))
        let backup = Backup(categories: [], comics: [], settings: BackupSettings(), externalRepos: [repo])
        let decoded = try JSONDecoder().decode(Backup.self, from: JSONEncoder().encode(backup))
        #expect(decoded.externalRepos == [repo])
    }

    @Test func restoreOffersOnlyNewWebRepositoriesOfAKnownKindOnce() {
        func repo(_ url: String, kind: String? = nil) -> BackupExternalRepo {
            BackupExternalRepo(url: url, name: url, website: "", fingerprint: "ab", addedAt: Date(timeIntervalSince1970: 5), kind: kind)
        }
        let backup = [
            repo("https://new.test/repo.json"),
            repo("https://new.test/repo.json"),
            repo("https://added.test/repo.json"),
            repo("http://nas.local/plugins.min.json", kind: "lnreader"),
            repo("https://other.test/repo.json", kind: ""),
            repo("file:///etc/repo.json"),
            repo("javascript:alert(1)"),
            repo("https:///no-host"),
            repo("not a link"),
            repo("https://future.test/repo.json", kind: "something-new"),
        ]
        let offered = BackupExternalRepo.offered(backup, known: ["https://added.test/repo.json"]).map(\.url)
        #expect(offered == ["https://new.test/repo.json", "http://nas.local/plugins.min.json", "https://other.test/repo.json"])
    }
}
