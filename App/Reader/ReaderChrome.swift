import ReaderCore
import SwiftUI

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

/// Back, the chapter title with the series name under it, and the Aa button that opens reader settings.
struct ReaderTopBar: View {
    let title: String
    var subtitle: String?
    var incognito = false
    let backSymbol: String
    let backLabel: String
    let onBack: () -> Void
    let onSettings: () -> Void

    var body: some View {
        ZStack {
            VStack(spacing: 1) {
                HStack(spacing: 4) {
                    if incognito {
                        Image(systemName: "eye.slash")
                            .font(.caption.weight(.semibold))
                            .accessibilityLabel("Incognito")
                    }
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 60)
            .frame(maxWidth: .infinity)

            HStack(spacing: 8) {
                ChromeIconButton(symbol: backSymbol, label: backLabel, bar: true, action: onBack)
                Spacer(minLength: 0)
                Button(action: onSettings) {
                    Text("Aa")
                        .font(.system(size: 17, weight: .semibold, design: .serif))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .modifier(CircleChrome(bar: true))
                .accessibilityLabel("Reader settings")
            }
        }
    }
}

/// Current page, the track, and the total. Right-to-left flips the track so it follows the reading order.
/// Glass draws a material capsule; classic draws the flat #161618 bar.
struct ReaderBottomBar: View {
    let page: Int
    let count: Int
    let rtl: Bool
    let goTo: (Int) -> Void

    var body: some View {
        if count > 1 {
            HStack(spacing: 10) {
                Text("\(page + 1)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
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
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .modifier(ScrubberChrome())
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
        }
    }
}

/// VoiceOver chapter jumps. Passed only when that neighbor exists, so the action is absent at either end.
struct ChapterJumpActions: ViewModifier {
    var previous: (() -> Void)?
    var next: (() -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let previous, let next {
            content
                .accessibilityAction(named: Text("Previous chapter")) { previous() }
                .accessibilityAction(named: Text("Next chapter")) { next() }
        } else if let previous {
            content.accessibilityAction(named: Text("Previous chapter")) { previous() }
        } else if let next {
            content.accessibilityAction(named: Text("Next chapter")) { next() }
        } else {
            content
        }
    }
}

private struct ScrubberChrome: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if ReaderGlass.isOn {
            content.chromeGlass(Capsule())
        } else {
            content.background(ReaderGlass.classicFill, in: Capsule())
        }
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

/// The mid-chapter sheet: mode, direction, and brightness. Everything else is one step deeper.
/// Settings > Reader uses `ReaderSettingsControls` for the app defaults. Bindings are what the reader is showing,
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
    /// The page currently on screen, so the full settings can add or remove its bookmark.
    var pageBookmarked = false
    var toggleBookmark: (() -> Void)? = nil
    var onPreviousChapter: (() -> Void)? = nil
    var onNextChapter: (() -> Void)? = nil
    var previousChapterEnabled = false
    var nextChapterEnabled = false
    @State private var showAll = false
    @State private var detent: PresentationDetent = .height(420)

    private var modeFooter: String {
        if let modeScope {
            "Saved for \(modeScope). Strip is the webtoon layout."
        } else {
            "Strip is the webtoon layout."
        }
    }

    var body: some View {
        NavigationStack {
            ReaderQuickSettings(mode: $mode, brightness: $brightness) { showAll = true }
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(isPresented: $showAll) { fullSettings }
        }
        .presentationDetents([.height(420), .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .onChange(of: showAll) { _, on in
            if on { detent = .large }
        }
    }

    private var fullSettings: some View {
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
            jump: { index in
                dismiss()
                jump(index)
            },
            pageBookmarked: pageBookmarked,
            toggleBookmark: toggleBookmark.map { toggle in { toggle() } },
            onPreviousChapter: onPreviousChapter.map { action in
                {
                    dismiss()
                    action()
                }
            },
            onNextChapter: onNextChapter.map { action in
                {
                    dismiss()
                    action()
                }
            },
            previousChapterEnabled: previousChapterEnabled,
            nextChapterEnabled: nextChapterEnabled
        )
        .navigationTitle("Reader")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar { Button("Done") { dismiss() } }
    }
}

/// Mode, direction, and brightness. The three controls people change without leaving the chapter.
struct ReaderQuickSettings: View {
    @Binding var mode: ReadingMode
    @Binding var brightness: Double
    let showAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReaderLayoutPicker(
                mode: Binding(get: { mode }, set: { if let picked = $0 { mode = picked } }),
                allowsAutomatic: false
            )
            .padding(.horizontal, 18)
            .padding(.top, 12)
            HStack(spacing: 12) {
                Image(systemName: "sun.max.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Slider(value: $brightness, in: 0.2...1) { Text("Brightness") }
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            Button(action: showAll) {
                HStack(spacing: 6) {
                    Text("All reader settings")
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 22)
            .accessibilityLabel("All reader settings")
            Spacer(minLength: 0)
        }
        .accessibilityIdentifier("reader-quick-sheet")
    }
}

/// Paged / Strip and Right to left / Left to right, written through the single `ReadingMode` value.
/// Strip keeps the last paged direction for this visit so switching back does not invent a new one.
struct ReaderLayoutPicker: View {
    @Binding var mode: ReadingMode?
    var allowsAutomatic: Bool
    /// Direction last used for paged reading during this visit. Nil until the reader leaves paged mode.
    @State private var rememberedLTR: Bool?

    private enum Layout: Hashable { case automatic, paged, strip }

    private var layout: Layout {
        switch mode {
        case .vertical: .strip
        case .ltr, .rtl: .paged
        case nil: allowsAutomatic ? .automatic : .paged
        }
    }

    private var directionLTR: Bool {
        switch mode {
        case .ltr: true
        case .rtl: false
        case .vertical, nil: rememberedLTR ?? false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Mode")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Picker("Mode", selection: layoutBinding) {
                    if allowsAutomatic { Text("Automatic").tag(Layout.automatic) }
                    Text("Paged").tag(Layout.paged)
                    Text("Strip").tag(Layout.strip)
                }
                .pickerStyle(.segmented)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Direction")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Picker("Direction", selection: directionBinding) {
                    Text("Right to left").tag(false)
                    Text("Left to right").tag(true)
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var layoutBinding: Binding<Layout> {
        Binding(
            get: { layout },
            set: { choice in
                switch choice {
                case .automatic:
                    mode = nil
                case .paged:
                    mode = directionLTR ? .ltr : .rtl
                case .strip:
                    if rememberedLTR == nil { rememberedLTR = mode == .ltr }
                    mode = .vertical
                }
            }
        )
    }

    private var directionBinding: Binding<Bool> {
        Binding(
            get: { directionLTR },
            set: { ltr in
                let shown = directionLTR
                rememberedLTR = ltr
                // A segmented control can write its current value when it appears. That must not
                // turn Strip into paged reading. A different value is the reader choosing a direction.
                if (mode == .vertical || mode == nil), ltr == shown { return }
                mode = ltr ? .ltr : .rtl
            }
        )
    }
}

/// Every reader setting, on one page. The in-reader sheet opens this behind "All reader settings".
/// More > Reader uses it for the app defaults, including Automatic.
struct ReaderSettingsControls: View {
    /// Nil is Automatic, and only Settings offers that choice.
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
    /// Shown under the display section. The sheet leaves this nil.
    var sectionFooter: String? = nil
    var pageBookmarked = false
    var toggleBookmark: (() -> Void)? = nil
    var onPreviousChapter: (() -> Void)? = nil
    var onNextChapter: (() -> Void)? = nil
    var previousChapterEnabled = false
    var nextChapterEnabled = false
    /// App defaults only. The open-chapter sheet leaves these nil.
    var hapticsEnabled: Binding<Bool>? = nil
    var chapterAlerts: Binding<Bool>? = nil

    var body: some View {
        List {
            Section {
                ReaderLayoutPicker(mode: $mode, allowsAutomatic: showsAutomatic)
                    .padding(.vertical, 4)
            } footer: {
                Text(modeFooter)
            }
            if let sectionFooter {
                Section {
                    displayRows
                } footer: {
                    Text(sectionFooter)
                }
            } else {
                Section {
                    displayRows
                }
            }
            if toggleBookmark != nil || !bookmarks.isEmpty {
                Section("Bookmarks") {
                    if let toggleBookmark {
                        Button(pageBookmarked ? "Remove bookmark" : "Add bookmark", action: toggleBookmark)
                    }
                    ForEach(bookmarks, id: \.self) { index in
                        Button("Page \(index + 1)") { jump(index) }
                    }
                }
            }
            if onPreviousChapter != nil || onNextChapter != nil {
                Section {
                    if let onPreviousChapter {
                        Button("Previous chapter", action: onPreviousChapter)
                            .disabled(!previousChapterEnabled)
                            .accessibilityIdentifier("previous-chapter")
                    }
                    if let onNextChapter {
                        Button("Next chapter", action: onNextChapter)
                            .disabled(!nextChapterEnabled)
                            .accessibilityIdentifier("next-chapter")
                    }
                }
            }
            if hapticsEnabled != nil || chapterAlerts != nil {
                Section {
                    if let hapticsEnabled {
                        Toggle("Page-turn haptics", isOn: hapticsEnabled)
                    }
                    if let chapterAlerts {
                        Toggle("New-chapter alerts (Pro)", isOn: chapterAlerts)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var displayRows: some View {
        backgroundPicker
        keepAwakeToggle
        if UIDevice.current.userInterfaceIdiom == .pad {
            Toggle("Two-page spreads in landscape", isOn: $spreads)
        }
        brightnessRow
        nightLightToggle
        if nightLight { warmthSlider }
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
