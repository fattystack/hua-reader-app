import Observation
import ReaderCore
import StoreKit

/// StoreKit 2 entitlements behind one `isPro` flag.
@MainActor @Observable
final class ProStore {
    private(set) var products: [Product] = []
    private(set) var isPro = false
    private(set) var trialEligible = false
    var errorMessage: String?

    #if DEBUG
    /// `-UITestPro` / `-UITestFree` pin the state so UI tests don't depend on StoreKit.
    private let forced: Bool? = {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-UITestPro") ? true : arguments.contains("-UITestFree") ? false : nil
    }()
    #endif

    @ObservationIgnored private var updates: Task<Void, Never>?

    init() {
        #if DEBUG
        if let forced { isPro = forced }
        #endif
        updates = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let transaction) = update { await transaction.finish() }
                await self?.refresh()
            }
        }
        Task { await load() }
    }

    func load() async {
        do {
            let loaded = try await Product.products(for: ProAccess.productIDs)
            products = loaded.sorted {
                ProAccess.productIDs.firstIndex(of: $0.id)! < ProAccess.productIDs.firstIndex(of: $1.id)!
            }
            if let group = loaded.compactMap(\.subscription?.subscriptionGroupID).first {
                trialEligible = await Product.SubscriptionInfo.isEligibleForIntroOffer(for: group)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        await refresh()
    }

    func refresh() async {
        #if DEBUG
        if forced != nil { return }
        #endif
        var pro = false
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, transaction.revocationDate == nil,
               ProAccess.productIDs.contains(transaction.productID) {
                pro = true
            }
        }
        isPro = pro
    }

    func purchase(_ product: Product) async {
        errorMessage = nil
        do {
            if case .success(.verified(let transaction)) = try await product.purchase() {
                await transaction.finish()
                await refresh()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func restore() async {
        errorMessage = nil
        do {
            try await AppStore.sync()
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
