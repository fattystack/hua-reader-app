import XCTest
@testable import ReaderCore

final class LoadFailureTests: XCTestCase {
    private struct SourceError: LocalizedError {
        var errorDescription: String? { "The source threw." }
    }

    func testCancellationErrorsNeverGiveAReason() {
        XCTAssertNil(LoadFailure.reason(CancellationError()))
        XCTAssertNil(LoadFailure.reason(URLError(.cancelled)))
        XCTAssertNil(LoadFailure.reason(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
    }

    func testAnyErrorFromACancelledLoadGivesNoReason() {
        XCTAssertNil(LoadFailure.reason(SourceError(), cancelled: true))
        XCTAssertNil(LoadFailure.reason(URLError(.notConnectedToInternet), cancelled: true))
    }

    /// The default reads `Task.isCancelled`, so a catch block only needs `LoadFailure.reason(error)`.
    func testALoadCancelledMidFlightNeverSetsTheErrorState() async {
        let task = Task { () -> String? in
            do {
                try await Task.sleep(for: .seconds(30))
                return nil
            } catch {
                return LoadFailure.reason(error)
            }
        }
        task.cancel()
        let reason = await task.value
        XCTAssertNil(reason)

        let late = Task { () -> String? in
            while !Task.isCancelled { await Task.yield() }
            return LoadFailure.reason(SourceError())
        }
        late.cancel()
        let lateReason = await late.value
        XCTAssertNil(lateReason)
    }

    func testRealFailuresKeepTheirReason() {
        XCTAssertEqual(LoadFailure.reason(SourceError()), "The source threw.")
        XCTAssertEqual(LoadFailure.reason(URLError(.notConnectedToInternet)),
                       URLError(.notConnectedToInternet).localizedDescription)
        XCTAssertEqual(LoadFailure.reason(URLError(.timedOut)), URLError(.timedOut).localizedDescription)
    }
}
