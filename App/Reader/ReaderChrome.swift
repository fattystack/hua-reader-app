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

/// Which look the reader draws. Classic is iOS below 26, or `UIDesignRequiresCompatibility` on 26.
enum ReaderGlass {
    static var isOn: Bool {
        guard #available(iOS 26, *) else { return false }
        return Bundle.main.object(forInfoDictionaryKey: "UIDesignRequiresCompatibility") as? Bool != true
    }

    /// #161618 at 95%, the classic card and bar fill.
    static let classicFill = Color(red: 22 / 255, green: 22 / 255, blue: 24 / 255).opacity(0.95)
}

extension View {
    /// Liquid Glass on iOS 26+, a material below.
    @ViewBuilder
    func chromeGlass<S: Shape>(_ shape: S) -> some View {
        if #available(iOS 26, *), ReaderGlass.isOn {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }

    /// The reader's top bar. Glass like `chromeGlass`; classic is the flat #161618 fill with a white 12% hairline.
    @ViewBuilder
    func topBarGlass<S: InsettableShape>(_ shape: S) -> some View {
        if ReaderGlass.isOn {
            chromeGlass(shape)
        } else {
            background(ReaderGlass.classicFill, in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.12), lineWidth: 1) }
        }
    }

    /// Top bar title: 14 on glass, 16 classic.
    func barTitleFont() -> some View {
        font(.system(size: ReaderGlass.isOn ? 14 : 16, weight: .semibold))
    }

    /// Top bar subtitle: 11 at 60% on glass, 12 at 55% classic.
    func barSubtitleFont() -> some View {
        font(.system(size: ReaderGlass.isOn ? 11 : 12))
            .foregroundStyle(.white.opacity(ReaderGlass.isOn ? 0.6 : 0.55))
    }
}

/// A round 44pt glass button for the reader chrome.
struct ChromeIconButton: View {
    let symbol: String
    let label: String
    var tint: Color = .primary
    var weight: Font.Weight = .semibold
    var disabled = false
    /// Sits in the top bar, so classic draws the bar fill instead of a material.
    var bar = false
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
        .modifier(CircleChrome(bar: bar))
        .disabled(disabled)
        .accessibilityLabel(label)
    }
}

private struct CircleChrome: ViewModifier {
    var bar: Bool

    func body(content: Content) -> some View {
        if bar { content.topBarGlass(Circle()) } else { content.chromeGlass(Circle()) }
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
    /// Nil keeps the page-only enablement. Set when the chapter transition can be stepped onto.
    var previousEnabled: Bool? = nil
    var nextEnabled: Bool? = nil
    var onPrevious: (() -> Void)? = nil
    var onNext: (() -> Void)? = nil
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
            .chromeGlass(Capsule())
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
            stepButton("backward.end.fill", "Previous page", disabled: previousEnabled.map { !$0 } ?? (page == 0)) {
                if let onPrevious { onPrevious() }
                else { goTo(slots.settledPage(slot: max(slots.slot(of: page) - 1, 0))) }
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
            stepButton("forward.end.fill", "Next page", disabled: nextEnabled.map { !$0 } ?? (page >= count - 1)) {
                if let onNext { onNext() }
                else { goTo(slots.settledPage(slot: min(slots.slot(of: page) + 1, max(slots.slotCount - 1, 0)))) }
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
    /// Replaces the fraction, for example "Chapter end".
    var title: String? = nil

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 4) {
                if incognito { Image(systemName: "eye.slash").accessibilityLabel("Incognito") }
                Text(title ?? "\(page + 1) / \(max(count, 1))")
            }
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.black.opacity(0.55), in: Capsule())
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

/// Amber wash sized by whoever places it. Put it on the page image, not the screen, so the letterbox stays untinted.
/// It does not take taps.
struct NightLightOverlay: View {
    var enabled: Bool
    var warmth: Double
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let amount = NightLight.opacity(enabled: enabled, warmth: warmth)
        if amount > 0 {
            Color(red: NightLight.red, green: NightLight.green, blue: NightLight.blue)
                .opacity(amount)
                .blendMode(NightLight.usesMultiply(reduceTransparency: reduceTransparency) ? .multiply : .normal)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Mihon-style reader settings for the open comic or series. The controls are `ReaderSettingsControls`;
/// Settings > Reader uses that same view for the app defaults. Bindings are what the reader is showing,
/// so the pages update behind the sheet.
struct ReaderSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var mode: ReadingMode
    /// "this comic" or "this series" when a pick is stored. Nil when it lasts only for this opening.
    var modeScope: String? = nil
    @Binding var backgroundRaw: String
    @Binding var brightness: Double
    @Binding var keepAwake: Bool
    @Binding var spreads: Bool
    @Binding var nightLight: Bool
    @Binding var warmth: Double
    var bookmarks: [Int] = []
    var jump: (Int) -> Void = { _ in }

    private var modeFooter: String {
        if let modeScope {
            "Saved for \(modeScope). Vertical is the webtoon layout."
        } else {
            "Vertical is the webtoon layout."
        }
    }

    var body: some View {
        NavigationStack {
            ReaderSettingsControls(
                mode: Binding(get: { mode }, set: { if let picked = $0 { mode = picked } }),
                modeFooter: modeFooter,
                backgroundRaw: $backgroundRaw,
                keepAwake: $keepAwake,
                spreads: $spreads,
                brightness: $brightness,
                nightLight: $nightLight,
                warmth: $warmth,
                bookmarks: bookmarks,
                jump: jump
            )
            .navigationTitle("Reader settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

/// Reading mode, General, and Filter. The in-reader sheet and Settings > Reader both use this.
struct ReaderSettingsControls: View {
    /// Nil is Automatic, and only Settings offers that row.
    @Binding var mode: ReadingMode?
    var showsAutomatic = false
    var modeFooter: String
    @Binding var backgroundRaw: String
    @Binding var keepAwake: Bool
    @Binding var spreads: Bool
    @Binding var brightness: Double
    @Binding var nightLight: Bool
    @Binding var warmth: Double
    var bookmarks: [Int] = []
    var jump: (Int) -> Void = { _ in }
    /// Shown under General and Filter. The sheet leaves this nil so those sections stay as they are.
    var sectionFooter: String? = nil

    @State private var tab = ReaderSettingsTab.reading

    var body: some View {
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
    }

    private var readingMode: some View {
        Section {
            if showsAutomatic {
                modeRow(value: nil, symbol: "wand.and.stars", label: "Automatic", hint: "Follows the pages")
                modeChoices
            } else {
                modeChoices
            }
        } footer: {
            Text(modeFooter)
        }
    }

    private var modeChoices: some View {
        ForEach(ReadingMode.allCases) { item in
            modeRow(value: item, symbol: item.symbol, label: item.label, hint: item.hint)
        }
    }

    private func modeRow(value: ReadingMode?, symbol: String, label: String, hint: String) -> some View {
        Button { mode = value } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if mode == value {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label), \(hint)")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityAddTraits(mode == value ? .isSelected : AccessibilityTraits())
    }

    @ViewBuilder
    private var general: some View {
        if let sectionFooter {
            Section {
                backgroundPicker
                keepAwakeToggle
                if UIDevice.current.userInterfaceIdiom == .pad {
                    Toggle("Two-page spreads in landscape", isOn: $spreads)
                }
            } footer: {
                Text(sectionFooter)
            }
        } else {
            Section {
                backgroundPicker
                keepAwakeToggle
                if UIDevice.current.userInterfaceIdiom == .pad {
                    Toggle("Two-page spreads in landscape", isOn: $spreads)
                }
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

    private var backgroundPicker: some View {
        Picker("Background", selection: $backgroundRaw) {
            ForEach(ReaderBackground.allCases) { Text($0.label).tag($0.rawValue) }
        }
        .pickerStyle(.segmented)
    }

    private var keepAwakeToggle: some View {
        Toggle("Keep screen on", isOn: $keepAwake)
    }

    @ViewBuilder
    private var filter: some View {
        if let sectionFooter {
            Section {
                brightnessRow
                nightLightToggle
                if nightLight { warmthSlider }
            } footer: {
                Text(sectionFooter)
            }
        } else {
            Section {
                brightnessRow
                nightLightToggle
                if nightLight { warmthSlider }
            }
        }
    }

    private var brightnessRow: some View {
        HStack {
            Image(systemName: "sun.min").accessibilityHidden(true)
            Slider(value: $brightness, in: 0.2...1) { Text("Brightness") }
            Image(systemName: "sun.max").accessibilityHidden(true)
        }
    }

    private var nightLightToggle: some View {
        Toggle("Night light", isOn: $nightLight)
            .accessibilityLabel("Night light")
    }

    private var warmthSlider: some View {
        HStack {
            Image(systemName: "sun.max").accessibilityHidden(true)
            Slider(value: $warmth, in: 0...1) { Text("Warmth") }
                .accessibilityValue("\(Int((NightLight.clampedWarmth(warmth) * 100).rounded())) percent")
            Image(systemName: "moon.fill").accessibilityHidden(true)
        }
    }
}
