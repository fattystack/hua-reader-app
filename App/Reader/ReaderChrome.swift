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

extension View {
    /// The bottom control bar. Liquid Glass on iOS 26, the system toolbar material on earlier releases.
    /// `glassEffect` is iOS 26 only; the deployment target is older, so the call stays inside the check.
    @ViewBuilder
    func readerBarChrome() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular, in: Capsule())
        } else {
            background(.bar, in: Capsule())
        }
    }
}

/// Previous page, the page slider and next page, plus the one settings button.
/// Right-to-left flips only the page controls. The gear stays on the trailing edge, and the whole row is one
/// bar so it cannot clip the way the old full-width mode capsule did.
struct ReaderBottomBar: View {
    let page: Int
    let count: Int
    let perSlot: Int
    let rtl: Bool
    let goTo: (Int) -> Void
    let onSettings: () -> Void

    var body: some View {
        if count > 1 {
            HStack(spacing: 4) {
                pageControls
                    .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
                settingsButton
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 44)
            .readerBarChrome()
        } else {
            HStack {
                Spacer(minLength: 0)
                ChromeIconButton(symbol: "gearshape", label: "Reader settings", action: onSettings)
            }
        }
    }

    private var settingsButton: some View {
        Button(action: onSettings) {
            Image(systemName: "gearshape")
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reader settings")
    }

    private var pageControls: some View {
        let slots = PageSlots(count: count, perSlot: perSlot)
        return HStack(spacing: 4) {
            stepButton("backward.end.fill", "Previous page", disabled: page == 0) {
                goTo(slots.settledPage(slot: max(slots.slot(of: page) - 1, 0)))
            }
            HStack(spacing: 8) {
                Text("\(page + 1)")
                    .font(.caption.monospacedDigit())
                    .fixedSize()
                Slider(
                    value: Binding(
                        get: { Double(page) },
                        set: { goTo(Int($0.rounded())) }
                    ),
                    in: 0...Double(max(count - 1, 1)),
                    step: 1
                ) { Text("Page") }
                .accessibilityValue("Page \(page + 1) of \(count)")
                Text("\(count)")
                    .font(.caption.monospacedDigit())
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            stepButton("forward.end.fill", "Next page", disabled: page >= count - 1) {
                goTo(slots.settledPage(slot: min(slots.slot(of: page) + 1, max(slots.slotCount - 1, 0))))
            }
        }
    }

    private func stepButton(_ symbol: String, _ label: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .fixedSize()
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(label)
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

enum ReaderSettingsTab: String, CaseIterable, Identifiable {
    case reading = "Reading mode"
    case general = "General"
    case filter = "Filter"

    var id: String { rawValue }
}

/// Amber wash over the page image only. The chrome is drawn above this, and the view does not take taps.
struct NightLightOverlay: View {
    @AppStorage(NightLight.enabledKey) private var enabled = false
    @AppStorage(NightLight.warmthKey) private var warmth = NightLight.defaultWarmth
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let amount = NightLight.opacity(enabled: enabled, warmth: warmth)
        if amount > 0 {
            Color(red: NightLight.red, green: NightLight.green, blue: NightLight.blue)
                .opacity(amount)
                .blendMode(NightLight.usesSoftLight(reduceTransparency: reduceTransparency) ? .softLight : .normal)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Mihon-style reader settings. Reading mode, the old display options, and the night-light filter.
/// Writes go straight to the same storage the reader watches, so the pages update behind the sheet.
struct ReaderSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var mode: ReadingMode
    /// "this comic" or "this series" when a pick is stored. Nil when it lasts only for this opening.
    var modeScope: String? = nil
    var bookmarks: [Int] = []
    var jump: (Int) -> Void = { _ in }

    @AppStorage("readerBackground") private var backgroundRaw = ReaderBackground.black.rawValue
    @AppStorage("readerBrightness") private var brightness = 1.0
    @AppStorage("readerKeepAwake") private var keepAwake = true
    @AppStorage("readerSpreads") private var spreads = true
    @AppStorage(NightLight.enabledKey) private var nightLight = false
    @AppStorage(NightLight.warmthKey) private var warmth = NightLight.defaultWarmth
    @State private var tab = ReaderSettingsTab.reading

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Settings section", selection: $tab) {
                    ForEach(ReaderSettingsTab.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)
                List {
                    switch tab {
                    case .reading: readingMode
                    case .general: general
                    case .filter: filter
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("Reader settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private var readingMode: some View {
        Section {
            ForEach(ReadingMode.allCases) { item in
                Button { mode = item } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.symbol)
                            .frame(width: 24)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.label)
                            Text(item.hint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if mode == item {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.accentColor)
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.label), \(item.hint)")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(mode == item ? .isSelected : AccessibilityTraits())
            }
        } footer: {
            if let modeScope {
                Text("Saved for \(modeScope). Vertical is the webtoon layout.")
            } else {
                Text("Vertical is the webtoon layout.")
            }
        }
    }

    @ViewBuilder
    private var general: some View {
        Section {
            Picker("Background", selection: $backgroundRaw) {
                ForEach(ReaderBackground.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            Toggle("Keep screen on", isOn: $keepAwake)
            if UIDevice.current.userInterfaceIdiom == .pad {
                Toggle("Two-page spreads in landscape", isOn: $spreads)
            }
        }
        if !bookmarks.isEmpty {
            Section("Bookmarks") {
                ForEach(bookmarks, id: \.self) { index in
                    Button("Page \(index + 1)") { jump(index) }
                }
            }
        }
    }

    private var filter: some View {
        Section {
            HStack {
                Image(systemName: "sun.min").accessibilityHidden(true)
                Slider(value: $brightness, in: 0.2...1) { Text("Brightness") }
                Image(systemName: "sun.max").accessibilityHidden(true)
            }
            Toggle("Night light", isOn: $nightLight)
                .accessibilityLabel("Night light")
            if nightLight {
                HStack {
                    Image(systemName: "sun.max").accessibilityHidden(true)
                    Slider(value: $warmth, in: 0...1) { Text("Warmth") }
                        .accessibilityValue("\(Int((NightLight.clampedWarmth(warmth) * 100).rounded())) percent")
                    Image(systemName: "moon.fill").accessibilityHidden(true)
                }
            }
        }
    }
}
