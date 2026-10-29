import ReaderCore
import SwiftUI

/// Controls shared by the library reader and the streamed reader, so both read the same way.
extension ReadingMode {
    var symbol: String {
        switch self {
        case .ltr: "text.justify.left"
        case .rtl: "text.justify.right"
        case .vertical: "iphone"
        }
    }
}

extension View {
    /// Liquid Glass on iOS 26+, a material below.
    @ViewBuilder
    func chromeGlass<S: Shape>(_ shape: S) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }
}

/// A round 44pt glass button for the reader chrome.
struct ChromeIconButton: View {
    let symbol: String
    let label: String
    var tint: Color = .primary
    var weight: Font.Weight = .semibold
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(weight))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .chromeGlass(Circle())
        .disabled(disabled)
        .accessibilityLabel(label)
    }
}

/// Left-to-right, right-to-left and vertical, plus the display settings button.
struct ReaderModeBar: View {
    @Binding var mode: ReadingMode
    let onDisplay: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ReadingMode.allCases) { item in
                Button { mode = item } label: {
                    Image(systemName: item.symbol)
                        .font(.title3)
                        .foregroundStyle(mode == item ? Color.accentColor : .primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.label), \(item.hint)")
                .accessibilityAddTraits(mode == item ? .isSelected : [])
            }
            Button(action: onDisplay) {
                Image(systemName: "sun.max")
                    .font(.title3)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Display settings")
        }
        .chromeGlass(Capsule())
    }
}

/// The page slider with a step button at each end. Right-to-left flips it so it matches the page turn direction.
struct ReaderPageSlider: View {
    let page: Int
    let count: Int
    let perSlot: Int
    let rtl: Bool
    let goTo: (Int) -> Void

    var body: some View {
        let slots = PageSlots(count: count, perSlot: perSlot)
        HStack(spacing: 10) {
            ChromeIconButton(symbol: "backward.end.fill", label: "Previous page", weight: .regular, disabled: page == 0) {
                goTo(slots.settledPage(slot: max(slots.slot(of: page) - 1, 0)))
            }
            HStack(spacing: 12) {
                Text("\(page + 1)").font(.caption.monospacedDigit())
                Slider(
                    value: Binding(
                        get: { Double(page) },
                        set: { goTo(Int($0.rounded())) }
                    ),
                    in: 0...Double(max(count - 1, 1)),
                    step: 1
                ) { Text("Page") }
                .accessibilityValue("Page \(page + 1) of \(count)")
                Text("\(count)").font(.caption.monospacedDigit())
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .chromeGlass(Capsule())
            ChromeIconButton(symbol: "forward.end.fill", label: "Next page", weight: .regular, disabled: page >= count - 1) {
                goTo(slots.settledPage(slot: min(slots.slot(of: page) + 1, slots.slotCount - 1)))
            }
        }
        .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }
}

/// "3 / 12" at the bottom while the chrome is hidden.
struct ReaderPagePill: View {
    let page: Int
    let count: Int
    var incognito = false

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 4) {
                if incognito { Image(systemName: "eye.slash").accessibilityLabel("Incognito") }
                Text("\(page + 1) / \(max(count, 1))")
            }
                .font(.caption.monospacedDigit())
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.bottom, 10)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct PageHaptic: ViewModifier {
    var enabled: Bool
    var page: Int

    // Not `if enabled { content.sensoryFeedback(...) } else { content }`: flipping that branch changes the view's
    // identity, which restarts every `.task` above it, such as a reader's page download.
    func body(content: Content) -> some View {
        content.sensoryFeedback(.impact(weight: .light, intensity: 0.45), trigger: page) { _, _ in enabled }
    }
}

/// Two pages share a slot on an iPad in landscape when spreads are on.
func readerPerSlot(spreads: Bool, size: CGSize) -> Int {
    spreads && UIDevice.current.userInterfaceIdiom == .pad && size.width > size.height ? 2 : 1
}
