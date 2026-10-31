@testable import Reader
import ReaderCore
import StoreKit
import StoreKitTest
import XCTest

@MainActor
final class ProStoreTests: XCTestCase {
    /// A real sandbox purchase against Reader.storekit, then Restore.
    func testPurchaseYearlyUnlocksPro() async throws {
        let config = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Reader.storekit")
        let session = try SKTestSession(contentsOf: config)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        // The simulator shares sandbox state with the app; leave it unsubscribed for UI tests.
        defer {
            session.clearTransactions()
            session.resetToDefaultState()
        }

        let store = ProStore()
        // storekitd can answer with no products right after the session starts, and for longer on a simulator that
        // CI has just erased and booted. Ask for up to 30 seconds; a warm simulator answers on the first try.
        for _ in 0..<60 where store.products.isEmpty {
            await store.load()
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTAssertEqual(store.products.count, 3, store.errorMessage ?? "no error")
        XCTAssertFalse(store.isPro)
        XCTAssertTrue(store.trialEligible)
        let yearly = try XCTUnwrap(store.products.first { $0.id.hasSuffix("yearly") })
        XCTAssertTrue(yearly.subscription?.introductoryOffer?.paymentMode == .freeTrial)

        await store.purchase(yearly)
        XCTAssertTrue(store.isPro)

        let fresh = ProStore()
        await fresh.restore()
        XCTAssertTrue(fresh.isPro)
    }
}
