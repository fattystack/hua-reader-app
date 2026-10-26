import ReaderCore
import StoreKit
import SwiftUI

struct PaywallView: View {
    @Environment(ProStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID = "com.fattystack.reader.pro.yearly"
    @State private var busy = false

    private var selected: Product? { store.products.first { $0.id == selectedID } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 44))
                            .foregroundStyle(.tint)
                        Text("Reader Pro")
                            .font(.largeTitle.bold())
                        Text("Reading stays free. Pro adds more servers and extras.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    features
                    if store.isPro {
                        Label("You have Reader Pro", systemImage: "checkmark.seal.fill")
                            .font(.headline)
                            .foregroundStyle(.green)
                    } else {
                        plans
                    }
                    terms
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let message = store.errorMessage {
                        Text(message).font(.footnote).foregroundStyle(.red)
                    }
                    if !store.isPro {
                        Button {
                            guard let selected else { return }
                            busy = true
                            Task {
                                await store.purchase(selected)
                                busy = false
                            }
                        } label: {
                            Text(buttonTitle)
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 28)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(selected == nil || busy)
                    }
                    Button("Restore Purchases") {
                        Task { await store.restore() }
                    }
                    .font(.subheadline)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.bar)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 14) {
            feature("server.rack", "Unlimited servers", "Free includes one.", soon: false)
            feature("icloud", "iCloud sync", "Progress and library across devices.", soon: true)
            feature("bell.badge", "New-chapter alerts", "Know when followed series update.", soon: true)
            feature("externaldrive.badge.timemachine", "Automatic backups", "Scheduled library backups.", soon: true)
            feature("app.badge", "Alternate icons", "Pick a different app icon.", soon: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func feature(_ icon: String, _ title: String, _ detail: String, soon: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.body.weight(.semibold))
                    if soon {
                        Text("Coming soon")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                }
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var plans: some View {
        VStack(spacing: 10) {
            ForEach(store.products) { product in
                Button {
                    selectedID = product.id
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(planName(product)).font(.body.weight(.semibold))
                            if let trial = trialText(product) {
                                Text(trial).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(priceText(product)).font(.body)
                        Image(systemName: product.id == selectedID ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(product.id == selectedID ? Color.accentColor : .secondary)
                    }
                    .padding(14)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.accentColor, lineWidth: product.id == selectedID ? 2 : 0)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(product.id == selectedID ? .isSelected : [])
            }
            if store.products.isEmpty {
                ProgressView().padding()
            }
        }
    }

    private func planName(_ product: Product) -> String {
        switch product.subscription?.subscriptionPeriod.unit {
        case .month: "Monthly"
        case .year: "Yearly"
        default: "Lifetime"
        }
    }

    private func priceText(_ product: Product) -> String {
        guard let unit = product.subscription?.subscriptionPeriod.unit else { return product.displayPrice }
        return "\(product.displayPrice) / \(unit == .year ? "year" : "month")"
    }

    /// "7-day free trial" from the product's own intro offer, only while the user is eligible.
    private func trialText(_ product: Product) -> String? {
        guard store.trialEligible, let offer = product.subscription?.introductoryOffer,
              offer.paymentMode == .freeTrial else { return nil }
        let days = offer.period.unit == .week ? offer.period.value * 7 : offer.period.value
        return "\(days)-day free trial"
    }

    private var buttonTitle: String {
        guard let selected else { return "Continue" }
        if trialText(selected) != nil { return "Start Free Trial" }
        return selected.subscription == nil ? "Buy for \(selected.displayPrice)" : "Subscribe"
    }

    private var terms: some View {
        VStack(spacing: 6) {
            Text("Subscriptions renew automatically unless canceled at least 24 hours before the period ends. Manage or cancel in Settings > Apple Account > Subscriptions. Payment is charged to your Apple Account. Lifetime is a one-time purchase.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Link("Terms of Use (Apple standard EULA)",
                 destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                .font(.caption)
        }
    }
}
