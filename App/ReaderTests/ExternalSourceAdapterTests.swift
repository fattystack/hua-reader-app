@testable import Reader
import XCTest

/// Never runs a real package: a fake adapter, plus the real engine pointed at junk files.
final class ExternalSourceAdapterTests: XCTestCase {
    private struct Fake: ExternalSourceAdapter {
        var delay: Duration = .zero
        var fail = false
        func wait() async throws {
            try await Task.sleep(for: delay)
            if fail { throw ExternalSourceError.failed("boom") }
        }
        func sources() async throws -> [ExternalSourceInfo] { try await wait(); return [ExternalSourceInfo(index: 0, name: "Fake", lang: "en")] }
        func popular(source: Int, page: Int) async throws -> ExternalSeriesPage { try await wait(); return ExternalSeriesPage(has_next: false, mangas: [ExternalSeries(title: "T", url: "/t")]) }
        func latest(source: Int, page: Int) async throws -> ExternalSeriesPage { try await popular(source: source, page: page) }
        func search(source: Int, page: Int, query: String) async throws -> ExternalSeriesPage { try await popular(source: source, page: page) }
        func update(source: Int, series: ExternalSeries, chapters: [ExternalChapter]) async throws -> ExternalUpdate { ExternalUpdate(manga: series, chapters: []) }
        func pages(source: Int, chapter: ExternalChapter) async throws -> [ExternalPage] { [] }
        func image(source: Int, page: ExternalPage) async throws -> Data { Data() }
    }

    func testFastCallPassesThrough() async throws {
        let adapter = TimedAdapter(base: Fake(), seconds: 5)
        let page = try await adapter.popular(source: 0, page: 1)
        XCTAssertEqual(page.mangas.map(\.title), ["T"])
    }

    func testSlowCallTimesOutQuicklyWithTheFriendlyMessage() async {
        let adapter = TimedAdapter(base: Fake(delay: .seconds(60)), seconds: 0.2)
        let start = Date()
        do {
            _ = try await adapter.search(source: 0, page: 1, query: "x")
            XCTFail("should time out")
        } catch {
            XCTAssertEqual(error.localizedDescription, "This source isn't responding.")
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testCancelledCallerStopsWaitingAtOnce() async {
        let adapter = TimedAdapter(base: Fake(delay: .seconds(60)), seconds: 60)
        let start = Date()
        let call = Task { try await adapter.search(source: 0, page: 1, query: "x") }
        try? await Task.sleep(for: .milliseconds(100))
        call.cancel()
        do { _ = try await call.value; XCTFail("should be cancelled") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testSourceErrorPassesThrough() async {
        let adapter = TimedAdapter(base: Fake(fail: true), seconds: 5)
        do {
            _ = try await adapter.sources()
            XCTFail("should fail")
        } catch {
            let failure = error as? ExternalSourceError
            XCTAssertEqual(failure?.message, "This source ran into a problem: boom")
            XCTAssertEqual(failure?.detail, "boom")
        }
    }

    func testFailureShowsAOneLineReasonAndKeepsTheRawText() {
        let blocked = ExternalSourceError.failed("uncaught HttpException: HTTP error 403")
        XCTAssertEqual(blocked.message, "This site is blocking the app (HTTP 403)")
        XCTAssertEqual(blocked.detail, "uncaught HttpException: HTTP error 403")

        let down = ExternalSourceError.failed("status 503 from the edge")
        XCTAssertEqual(down.message, "This site is blocking the app (HTTP 503)")

        let broken = ExternalSourceError.failed("GraphQL response is missing the 'data' field")
        XCTAssertTrue(broken.message.hasPrefix("This source is broken right now, try updating the extension."))
        XCTAssertTrue(broken.message.contains("GraphQL response is missing the 'data' field"))

        let engine = ExternalSourceError.failed("resolution error: class not found: Lkotlinx/serialization/json/JsonElementSerializer;\nmore")
        XCTAssertEqual(engine.message, "This source ran into a problem: resolution error: class not found: Lkotlinx/serialization/json/JsonElementSerializer;")
        XCTAssertEqual(engine.detail, "resolution error: class not found: Lkotlinx/serialization/json/JsonElementSerializer;\nmore")
    }

    func testNoResponseReadsAsOfflineNotAnEngineCrash() {
        // The engine's "HTTP 0" also means a site that is down; only the bridge's URLError decides offline.
        XCTAssertFalse(ExternalSourceError.failed("uncaught java.io.IOException: HTTP 0").isOffline)
        let offline = ExternalSourceError.offline(detail: "uncaught java.io.IOException: HTTP 0")
        XCTAssertTrue(offline.isOffline)
        XCTAssertEqual(offline.message, ExternalSourceError.offlineMessage)
        XCTAssertEqual(offline.detail, "uncaught java.io.IOException: HTTP 0")

        let urlError = ExternalSourceError.of(URLError(.notConnectedToInternet))
        XCTAssertTrue(urlError.isOffline)
        XCTAssertFalse(ExternalSourceError.of(URLError(.badServerResponse)).isOffline)
        XCTAssertFalse(ExternalSourceError.of(URLError(.cannotConnectToHost)).isOffline)
    }

    func testEngineReportsAMissingOrBrokenAPKInsteadOfCrashing() async throws {
        let missing = DexVMAdapter(apkPath: "/nonexistent/x.apk")
        do { _ = try await missing.sources(); XCTFail("should fail") } catch { XCTAssertTrue(error is ExternalSourceError) }

        let junk = FileManager.default.temporaryDirectory.appending(path: "junk-\(UUID().uuidString).apk")
        try Data("not an apk".utf8).write(to: junk)
        defer { try? FileManager.default.removeItem(at: junk) }
        let broken = DexVMAdapter(apkPath: junk.path)
        do { _ = try await broken.popular(source: 0, page: 1); XCTFail("should fail") } catch { XCTAssertTrue(error is ExternalSourceError) }
    }

    /// The Library refresh waits for a pause after the reader's calls, but not after its own or after images.
    func testIdleWaitFollowsTheReadersCallsOnly() async {
        let adapter = DexVMAdapter(apkPath: "/nonexistent/x.apk", idleAfter: .milliseconds(400))
        let clock = ContinuousClock()
        var waited = await clock.measure { await adapter.waitUntilIdle() }
        XCTAssertLessThan(waited, .milliseconds(100), "nothing asked yet")

        await ExternalSources.$inBackground.withValue(true) { _ = try? await adapter.sources() }
        _ = try? await adapter.image(source: 0, page: ExternalPage(index: 0, name: "", url: "", image_url: "https://example.com/a.jpg"))
        waited = await clock.measure { await adapter.waitUntilIdle() }
        XCTAssertLessThan(waited, .milliseconds(100), "the refresh's own calls and images don't hold it back")

        _ = try? await adapter.sources()
        waited = await clock.measure { await adapter.waitUntilIdle() }
        XCTAssertGreaterThan(waited, .milliseconds(300), "a reader's call does")
    }
}
