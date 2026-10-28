import UIKit
import XCTest

/// F19 Phase 0 spike. Hits the real network and skips unless DEXVM_APK_DIR points at the downloaded APKs
/// (pass it as TEST_RUNNER_DEXVM_APK_DIR to xcodebuild).
final class ExternalSourceSpikeTests: XCTestCase {
    static let apkDir = ProcessInfo.processInfo.environment["DEXVM_APK_DIR"]

    func log(_ s: String) { print("SPIKE \(s)") }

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

    /// Runs every call independently where it can, logs ok/fail + time + exact error, and fails the test if any call failed.
    func runApk(_ file: String, query: String = "one piece") async throws {
        guard let dir = Self.apkDir, !dir.isEmpty else { throw XCTSkip("set DEXVM_APK_DIR to run the spike") }
        let path = dir + "/" + file
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path), "missing \(path)")
        log("=== \(file)")
        let t0 = Date()
        let eng = try ExternalSourceEngine(apkPath: path)
        log(String(format: "open %.3fs", Date().timeIntervalSince(t0)))
        guard let srcs = await timed("sources", eng, { try await eng.sources() }), let s = srcs.first(where: { $0.lang == "en" }) ?? srcs.first else {
            return XCTFail("sources failed for \(file)")
        }
        log("source: \(s.name) [\(s.lang)] \(s.base_url) (of \(srcs.count))")
        var failed: [String] = []
        let pop = await timed("popular", eng) { try await eng.popular(source: s.index, page: 1) }
        if pop == nil { failed.append("popular") }
        let sr = await timed("search '\(query)'", eng) { try await eng.search(source: s.index, page: 1, query: query) }
        if sr == nil { failed.append("search") }
        log("popular: \(pop?.mangas.count ?? -1) items, search: \(sr?.mangas.count ?? -1) items")
        // Details/chapters/pages/image chain from the first popular item (or the first search hit).
        guard let m0 = pop?.mangas.first ?? sr?.mangas.first else { return XCTFail("no manga to continue with for \(file): \(failed)") }
        log("manga: '\(m0.title)' \(m0.url)")
        let d = await timed("details", eng) { try await eng.details(source: s.index, manga: m0) }
        if let d { log("details: '\(d.title)' author='\(d.author)' genre='\(d.genre)' desc=\(d.description.count) chars") } else { failed.append("details") }
        let chs = await timed("chapters", eng) { try await eng.chapters(source: s.index, manga: m0) }
        if let chs { log("chapters: \(chs.count), first '\(chs.first?.name ?? "")'") } else { failed.append("chapters") }
        if let c0 = chs?.first {
            let pages = await timed("pages", eng) { try await eng.pages(source: s.index, chapter: c0) }
            if let p0 = pages?.first {
                log("pages: \(pages!.count), first \(p0.image_url.isEmpty ? p0.url : p0.image_url)")
                let data = await timed("image", eng) { try await eng.image(source: s.index, page: p0) }
                if let data, let img = UIImage(data: data) {
                    log("image: \(data.count) bytes, decoded \(Int(img.size.width * img.scale))x\(Int(img.size.height * img.scale))")
                } else {
                    failed.append("image")
                    log("image: undecodable, \(data?.count ?? 0) bytes, head=\(String(decoding: (data ?? Data()).prefix(200), as: UTF8.self))")
                }
            } else { failed.append("pages") }
        } else { failed.append("pages(skipped)"); failed.append("image(skipped)") }
        log("RESULT \(file): " + (failed.isEmpty ? "all ok" : "FAILED \(failed)"))
        XCTAssertTrue(failed.isEmpty, "failed calls: \(failed)")
    }

    // One line per extension: add the APK file name here.
    func testMangapill() async throws { try await runApk("tachiyomi-en.mangapill-v1.6.0.apk") }
    func testMangaDex() async throws { try await runApk("tachiyomi-all.mangadex-v1.6.0.apk") }
    func testComicFury() async throws { try await runApk("tachiyomi-all.comicfury-v1.6.0.apk") }
    func testMangaFox() async throws { try await runApk("tachiyomi-en.mangafox-v1.6.2.apk") }
    func testWebtoons() async throws { try await runApk("tachiyomi-all.webtoons-v1.6.2.apk") }
    func testMangakakalot() async throws { try await runApk("tachiyomi-en.mangakakalot-v1.6.26.apk") }
    func testAsuraScans() async throws { try await runApk("tachiyomi-en.asurascans-v1.6.70.apk") }
    func testMangaFire() async throws { try await runApk("tachiyomi-all.mangafire-v1.6.35.apk") }
    func testMangaPlus() async throws { try await runApk("tachiyomi-all.mangaplus-v1.6.67.apk") }
    func testFlameComics() async throws { try await runApk("tachiyomi-en.flamecomics-v1.6.1.apk") }
}
