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


/// The mid-chapter sheet: mode, direction and brightness. Everything else is one step deeper, on the same page
/// as More > Reader. Mode and brightness are what the reader is showing, so the pages update behind the sheet.
struct ReaderSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var mode: ReadingMode
    @Binding var brightness: Double
    /// The app's appearance, for the full page. `preferredColorScheme(nil)` does not undo the quick sheet's dark.
    var appScheme: ColorScheme = .light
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
    @State private var height: CGFloat = 275

    var body: some View {
        NavigationStack {
            ReaderQuickSettings(mode: $mode, brightness: $brightness) { showAll = true }
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .frame(maxHeight: .infinity, alignment: .top)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(isPresented: $showAll) { allSettings }
        }
        .presentationDetents(showAll ? [.large] : [.height(height)])
        .presentationDragIndicator(.visible)
        .presentationBackground(showAll ? Color(.systemGroupedBackground) : ReaderQuickSettings.fill)
        // The quick sheet is dark like the reader. The full page follows the app appearance.
        .preferredColorScheme(showAll ? appScheme : .dark)
    }

    private var allSettings: some View {
        ReaderSettingsPage {
            if toggleBookmark != nil || !bookmarks.isEmpty {
                Section {
                    if let toggleBookmark {
                        Button(pageBookmarked ? "Remove bookmark" : "Add bookmark", action: toggleBookmark)
                    }
                    ForEach(bookmarks, id: \.self) { index in
                        Button("Page \(index + 1)") {
                            dismiss()
                            jump(index)
                        }
                    }
                } header: {
                    ListHeader("Bookmarks")
                }
            }
            if onPreviousChapter != nil || onNextChapter != nil {
                Section {
                    if let onPreviousChapter {
                        Button("Previous chapter") {
                            dismiss()
                            onPreviousChapter()
                        }
                        .disabled(!previousChapterEnabled)
                        .accessibilityIdentifier("previous-chapter")
                    }
                    if let onNextChapter {
                        Button("Next chapter") {
                            dismiss()
                            onNextChapter()
                        }
                        .disabled(!nextChapterEnabled)
                        .accessibilityIdentifier("next-chapter")
                    }
                }
            }
        }
    }
}

/// Mode, direction and brightness. The three controls people change without leaving the chapter.
struct ReaderQuickSettings: View {
    /// Figma's sheet fill, #1C1C1E.
    static let fill = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)

    @Binding var mode: ReadingMode
    @Binding var brightness: Double
    let showAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReaderLayoutPicker(
                mode: Binding(get: { mode }, set: { if let picked = $0 { mode = picked } }),
                allowsAutomatic: false
            )
            HStack(spacing: 12) {
                Image(systemName: "sun.max")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Slider(value: $brightness, in: 0.2...1) { Text("Brightness") }
                    .tint(.white)
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 8)
            Button(action: showAll) {
                HStack {
                    Text("All reader settings")
                        .font(.callout)
                        .foregroundStyle(Color.secondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color(.tertiaryLabel))
                }
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .accessibilityLabel("All reader settings")
        }
        // Room for the system grabber above the first header.
        .padding(.top, 13)
        .accessibilityIdentifier("reader-quick-sheet")
    }
}

/// Paged / Strip and Right to left / Left to right, written through the single `ReadingMode` value.
/// Strip keeps the last paged direction for this visit so switching back does not invent a new one.
/// The sheet shows two segmented controls. `menus` shows two settings rows instead.
struct ReaderLayoutPicker: View {
    @Binding var mode: ReadingMode?
    var allowsAutomatic: Bool
    var menus = false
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

    private var layouts: [Layout] { allowsAutomatic ? [.automatic, .paged, .strip] : [.paged, .strip] }

    private func label(_ layout: Layout) -> String {
        switch layout {
        case .automatic: "Automatic"
        case .paged: "Paged"
        case .strip: "Strip"
        }
    }

    private func label(ltr: Bool) -> String { ltr ? "Left to right" : "Right to left" }

    var body: some View {
        if menus {
            ReaderMenuRow(title: "Mode", selection: layoutBinding, options: layouts) { label($0) }
            ReaderMenuRow(title: "Direction", selection: directionBinding, options: [false, true]) { label(ltr: $0) }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                header("Mode")
                Picker("Mode", selection: layoutBinding) {
                    ForEach(layouts, id: \.self) { Text(label($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                header("Direction")
                Picker("Direction", selection: directionBinding) {
                    ForEach([false, true], id: \.self) { Text(label(ltr: $0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
            }
        }
    }

    private func header(_ title: String) -> some View {
        ListHeader(title)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 32)
            .padding(.top, 20)
            .padding(.bottom, 7)
            .accessibilityHidden(true)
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

/// A settings row with its value in grey on the right. Tapping it opens the choices as a menu.
struct ReaderMenuRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { Text(label($0)).tag($0) }
            }
        } label: {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                // Color, not .secondary: inside a Menu label .secondary takes the tint.
                Text(label(selection)).foregroundStyle(Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(label(selection))
    }
}

/// Every reader default, on one page: "All reader settings" in the reader and More > Reader.
/// Changes apply to the reader at once. Mode and direction are what new series open in.
/// `more` adds the sections only one of the two places shows.
struct ReaderSettingsPage<More: View>: View {
    @ViewBuilder var more: More
    @AppStorage(ReadingMode.defaultPreferenceKey) private var defaultModeRaw = "auto"
    @AppStorage(ReaderScale.key) private var scale = ReaderScale.fitScreen
    @AppStorage(ReaderTapLayout.key) private var tapLayout = ReaderTapLayout.sides
    @AppStorage(PageLayoutSettings.sidePaddingKey) private var sidePadding = 0
    @AppStorage(ReaderDisplaySettings.backgroundKey) private var background = ReaderBackground.black
    @AppStorage(PageLayoutSettings.cropBordersKey) private var cropBorders = false
    @AppStorage(ReaderDisplaySettings.keepAwakeKey) private var keepAwake = true
    @AppStorage(ReaderDisplaySettings.spreadsKey) private var spreads = true
    @AppStorage(NightLight.enabledKey) private var nightLight = false
    @AppStorage(NightLight.warmthKey) private var warmth = NightLight.defaultWarmth

    var body: some View {
        List {
            Section {
                ReaderLayoutPicker(
                    mode: Binding(
                        get: { ReadingMode(rawValue: defaultModeRaw) },
                        set: { defaultModeRaw = $0?.rawValue ?? "auto" }
                    ),
                    allowsAutomatic: true,
                    menus: true
                )
                ReaderMenuRow(title: "Scale", selection: $scale, options: ReaderScale.allCases) { $0.label }
                ReaderMenuRow(title: "Tap zones", selection: $tapLayout, options: ReaderTapLayout.allCases) { $0.label }
                ReaderMenuRow(title: "Side padding", selection: $sidePadding, options: PageLayoutSettings.sidePaddingOptions) { "\($0)%" }
                ReaderMenuRow(title: "Background", selection: $background, options: ReaderBackground.allCases) { $0.label }
                Toggle("Crop borders", isOn: $cropBorders)
                Toggle("Keep screen on", isOn: $keepAwake)
                if UIDevice.current.userInterfaceIdiom == .pad {
                    Toggle("Two-page spreads in landscape", isOn: $spreads)
                }
            } header: {
                ListHeader("Defaults for new series")
            } footer: {
                Text("Scale and crop borders apply to paged reading.")
            }
            Section {
                Toggle("Night light", isOn: $nightLight)
                if nightLight {
                    HStack {
                        Image(systemName: "sun.max").accessibilityHidden(true)
                        Slider(value: $warmth, in: 0...1) { Text("Warmth") }
                            .accessibilityValue("\(Int((NightLight.clampedWarmth(warmth) * 100).rounded())) percent")
                        Image(systemName: "moon.fill").accessibilityHidden(true)
                    }
                }
            }
            more
        }
        .navigationTitle("Reader")
        .navigationBarTitleDisplayMode(.inline)
    }
}
