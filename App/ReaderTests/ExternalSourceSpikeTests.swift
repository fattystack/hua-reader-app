import XCTest
@testable import Reader

/// F19 Phase 0 spike. Hits the real network; needs the APKs in the spike dir (not committed).
final class ExternalSourceSpikeTests: XCTestCase {
    static let apkDir = ProcessInfo.processInfo.environment["DEXVM_APK_DIR"]
        ?? "/Users/ericqiu/.claude/jobs/556f2c71/tmp/spike/apks"
    static let logPath = "/Users/ericqiu/.claude/jobs/556f2c71/tmp/spike/results.log"

    func log(_ s: String) {
        print("SPIKE \(s)")
        let line = s + "\n"
        if let h = FileHandle(forWritingAtPath: Self.logPath) { h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile() }
        else { try? line.write(toFile: Self.logPath, atomically: true, encoding: .utf8) }
    }

    func timed<T>(_ label: String, _ eng: ExternalSourceEngine, _ f: () async throws -> T) async -> T? {
        let n0 = eng.httpLog.count
        let t0 = Date()
        do {
            let r = try await f()
            let dt = Date().timeIntervalSince(t0)
            let net = eng.httpLog[n0...].reduce(0) { $0 + $1.seconds }
            log(String(format: "OK   %@ total=%.2fs http=%.2fs (%d requests)", label, dt, net, eng.httpLog.count - n0))
            return r
        } catch {
            log("FAIL \(label): \(error)")
            for h in eng.httpLog[n0...] { log("     http \(h.status) \(h.url)") }
            return nil
        }
    }

    func runApk(_ file: String) async throws {
        let path = Self.apkDir + "/" + file
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path), "missing \(path)")
        log("=== \(file)")
        let t0 = Date()
        let eng = try ExternalSourceEngine(apkPath: path)
        log(String(format: "open %.3fs", Date().timeIntervalSince(t0)))
        guard let srcs = await timed("sources", eng, { try await eng.sources() }), let s = srcs.first else {
            return XCTFail("sources failed for \(file)")
        }
        log("source: \(s.name) [\(s.lang)] \(s.base_url) (of \(srcs.count))")
        guard let pop = await timed("popular p1", eng, { try await eng.popular(source: s.index, page: 1) }),
              let m0 = pop.mangas.first else { return XCTFail("popular failed for \(file)") }
        log("popular: \(pop.mangas.count) items, first '\(m0.title)' \(m0.url) hasNext=\(pop.has_next)")
        guard let d = await timed("details", eng, { try await eng.details(source: s.index, manga: m0) }) else {
            return XCTFail("details failed for \(file)")
        }
        log("details: '\(d.title)' author='\(d.author)' genre='\(d.genre)' desc=\(d.description.count) chars")
        guard let chs = await timed("chapters", eng, { try await eng.chapters(source: s.index, manga: m0) }),
              let c0 = chs.first else { return XCTFail("chapters failed for \(file)") }
        log("chapters: \(chs.count), first '\(c0.name)' \(c0.url)")
        guard let pages = await timed("pages", eng, { try await eng.pages(source: s.index, chapter: c0) }),
              !pages.isEmpty else { return XCTFail("pages failed for \(file)") }
        log("pages: \(pages.count), first \(pages[0].image_url.isEmpty ? pages[0].url : pages[0].image_url)")
    }

    func testMangapill() async throws { try await runApk("tachiyomi-en.mangapill-v1.6.0.apk") }
    func testMangaDex() async throws { try await runApk("tachiyomi-all.mangadex-v1.6.0.apk") }
    func testComicFury() async throws { try await runApk("tachiyomi-all.comicfury-v1.6.0.apk") }
}
