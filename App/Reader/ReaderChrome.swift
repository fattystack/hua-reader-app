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
}

/// A round 44pt button for the reader chrome. In a bar it is the design's white 10% disc on the bar's glass;
/// on its own (the loading cover's close button) it draws its own glass.
struct ChromeIconButton: View {
    let symbol: String
    let label: String
    var tint: Color = .primary
    var weight: Font.Weight = .semibold
    var disabled = false
    /// Sits in the top bar or the control pill.
    var bar = false
    /// No disc or glass of its own: the caller draws the surface (the bottom bar's discs).
    var bare = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(weight))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .modifier(CircleChrome(bar: bar, bare: bare))
        .disabled(disabled)
        .accessibilityLabel(label)
    }
}

private struct CircleChrome: ViewModifier {
    var bar: Bool
    var bare = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if bare {
            content
        } else if bar {
            content.background(Theme.readerButtonFill, in: Circle())
        } else {
            content.chromeGlass(Circle())
        }
    }
}

/// v4 top bar: close on the left, the series over the chapter in the middle, and an empty 44pt slot on the
/// right so the titles stay centered. Full width and under the status bar: `safeArea` is the screen's safe area,
/// which the glass covers and the controls stay inside (the notch side in landscape included).
struct ReaderTopBar: View {
    let title: String
    var subtitle: String?
    var incognito = false
    let backSymbol: String
    let backLabel: String
    var safeArea = EdgeInsets()
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ChromeIconButton(symbol: backSymbol, label: backLabel, bar: true, action: onBack)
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
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.readerSubtitle)
                        .lineLimit(1)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            Color.clear
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.top, safeArea.lacksTopBand ? 12 : safeArea.top)
        .padding(.leading, safeArea.lacksTopBand ? safeArea.cornerSide : safeArea.leading)
        .padding(.trailing, safeArea.lacksTopBand ? safeArea.cornerSide : safeArea.trailing)
        .padding(.bottom, 10)
        .background(Theme.readerTopBarFill)
        .background(.ultraThinMaterial)
    }
}

extension EdgeInsets {
    /// The screen reports no status-bar band at the top and an inset on one side only, as the foldable iPhone's
    /// displays do: their camera and status bar sit in a top corner and come through as a side inset. Other iPhones
    /// report 20pt or more on top in portrait and the same inset on both sides in landscape, so they keep the plain
    /// safe-area layout.
    var lacksTopBand: Bool {
        top < 20 && abs(leading - trailing) > 1 && UIDevice.current.userInterfaceIdiom == .phone
    }

    /// One inset for both sides on such a screen, so the top bar's close button clears the rounded corner and the
    /// titles stay centered on the screen instead of shifting away from the camera side.
    var cornerSide: CGFloat { max(leading, trailing, 12) }
}

extension View {
    /// Places the reader's bottom bar: 20pt from the sides and 34pt off the bottom, clear of the notch in landscape.
    /// On a screen without a top band (the foldable iPhone) the side inset belongs to the camera in the top corner,
    /// not to the bottom of the screen, so the bar ignores it, stays centered, and stops at 600pt wide when open.
    @ViewBuilder
    func readerBottomBarPlacement(safeArea: EdgeInsets) -> some View {
        if safeArea.lacksTopBand {
            frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.bottom, max(safeArea.bottom, 28))
        } else {
            padding(.horizontal, 20)
                .padding(.leading, safeArea.leading)
                .padding(.trailing, safeArea.trailing)
                .padding(.bottom, 34)
        }
    }
}

/// v5 control bar, three floating pieces with 12pt of page between them: the bookmark disc, the pill with the page
/// slider and "14 / 22" between the chapter arrows, and the settings disc. The 44pt buttons sit 8pt inside their
/// 60pt discs, so the bar keeps v4's outer edges. Right-to-left flips the slider and the arrows so both follow the
/// reading order: there the left arrow is the next chapter. No bookmark disc when the reader has no chapter to
/// keep bookmarks on. The arrows are hidden when the chapter has no neighbor on either side, and a missing
/// neighbor greys out its arrow.
struct ReaderBottomBar: View {
    let page: Int
    let count: Int
    let rtl: Bool
    /// Replaces "14 / 22", for paged reading, which shows a joined page or a spread as "14–15 / 22" (`PageSlots.position`).
    var counter: String? = nil
    /// The bookmark disc. It keeps its own state, so a tap redraws only the disc, not this bar or the reader.
    var bookmark: ReaderBookmarkButton? = nil
    let goTo: (Int) -> Void
    var previousChapter: (() -> Void)? = nil
    var nextChapter: (() -> Void)? = nil
    let onSettings: () -> Void

    private var showsChapterArrows: Bool { previousChapter != nil || nextChapter != nil }

    var body: some View {
        HStack(spacing: 12) {
            if let bookmark { bookmark }
            HStack(spacing: showsChapterArrows ? 6 : 14) {
                if showsChapterArrows {
                    rtl ? chapterArrow(next: true) : chapterArrow(next: false)
                }
                PageSlider(page: page, count: count, rtl: rtl, goTo: goTo)
                Text(counter ?? "\(page + 1) / \(max(count, 1))")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.readerSubtitle)
                    .fixedSize()
                    .accessibilityHidden(true)
                if showsChapterArrows {
                    rtl ? chapterArrow(next: false) : chapterArrow(next: true)
                }
            }
            .padding(.horizontal, showsChapterArrows ? 6 : 18)
            .frame(height: 60)
            .readerBarSurface(Capsule())
            ChromeIconButton(symbol: "slider.horizontal.3", label: "Reader settings", tint: .white, bare: true, action: onSettings)
                .padding(8)
                .readerBarSurface(Circle())
        }
    }

    /// A bare chevron with a 44pt-tall hit area. Its direction follows where it sits, not which chapter it opens,
    /// so in right-to-left the left chevron opens the next chapter.
    private func chapterArrow(next: Bool) -> some View {
        let action = next ? nextChapter : previousChapter
        let pointsLeft = next == rtl
        return Button {
            action?()
        } label: {
            Image(systemName: pointsLeft ? "chevron.left" : "chevron.right")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .opacity(action == nil ? 0.3 : 1)
        .accessibilityLabel(next ? "Next chapter" : "Previous chapter")
    }
}

extension View {
    /// The dark frosted fill, hairline border and drop shadow of each piece of the reader's bottom bar.
    func readerBarSurface<S: InsettableShape>(_ shape: S) -> some View {
        background(Theme.readerPillFill, in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.strokeBorder(Theme.readerBarBorder, lineWidth: 1) }
            .shadow(color: Theme.readerBarShadow, radius: 15, y: 10)
    }
}

/// The page slider, drawn here so its thumb can be smaller than the system slider's: a 30x18 white capsule on a
/// 4pt track, accent up to the thumb. The whole 44pt-tall row takes the drag, so the small thumb keeps a full-size
/// hit area. Right-to-left puts page 1 at the right end. VoiceOver and UI tests see a system slider named "Page".
struct PageSlider: View {
    let page: Int
    let count: Int
    let rtl: Bool
    let goTo: (Int) -> Void

    private static let thumb = CGSize(width: 30, height: 18)
    private var last: Int { max(count - 1, 1) }
    /// Where the finger is while dragging. The thumb follows it at once; the reader is moved at most every 80 ms
    /// (each move redraws and decodes pages), and to the final page when the finger lifts.
    @State private var dragPage: Int?
    @State private var sent: (page: Int, at: ContinuousClock.Instant)?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let travel = max(width - Self.thumb.width, 1)
            let fraction = CGFloat(min(max(dragPage ?? page, 0), last)) / CGFloat(last)
            let thumbX = (rtl ? 1 - fraction : fraction) * travel
            let center = thumbX + Self.thumb.width / 2
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(height: 4)
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: rtl ? width - center : center, height: 4)
                    .offset(x: rtl ? center : 0)
                Capsule()
                    .fill(.white)
                    .frame(width: Self.thumb.width, height: Self.thumb.height)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .offset(x: thumbX)
            }
            .frame(width: width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    guard count > 1 else { return }
                    var f = min(max((drag.location.x - Self.thumb.width / 2) / travel, 0), 1)
                    if rtl { f = 1 - f }
                    let target = Int((f * CGFloat(last)).rounded())
                    dragPage = target
                    let now = ContinuousClock.now
                    if target != (sent?.page ?? page), sent.map({ now - $0.at > .milliseconds(80) }) ?? true {
                        sent = (target, now)
                        goTo(target)
                    }
                }
                .onEnded { _ in
                    if let dragPage, dragPage != (sent?.page ?? page) { goTo(dragPage) }
                    dragPage = nil
                    sent = nil
                }
            )
            // The offsets and drag math are absolute, so a right-to-left system language must not mirror them again.
            .environment(\.layoutDirection, .leftToRight)
        }
        .frame(height: 44)
        .opacity(count <= 1 ? 0.5 : 1)
        .accessibilityRepresentation {
            Slider(
                value: Binding(
                    get: { Double(page) },
                    set: { goTo(Int($0.rounded())) }
                ),
                in: 0...Double(last),
                step: 1
            ) { Text("Page") }
            .disabled(count <= 1)
            .accessibilityValue("Page \(page + 1) of \(max(count, 1))")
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

/// Two pages share a slot in landscape when spreads are on: on an iPad, and on the foldable iPhone opened up, whose
/// near-square inner screen fits two pages like a book. A regular iPhone in landscape (2:1 or wider) keeps one.
func readerPerSlot(spreads: Bool, size: CGSize) -> Int {
    guard spreads, size.width > size.height else { return 1 }
    switch UIDevice.current.userInterfaceIdiom {
    case .pad: return 2
    case .phone: return size.width / max(size.height, 1) < 1.6 ? 2 : 1
    default: return 1
    }
}

enum ReaderDevice {
    /// The phone has a near-square screen: the foldable iPhone, folded or open. Regular iPhones are 16:9 or longer.
    static var isFoldablePhone: Bool {
        let bounds = UIScreen.main.bounds.size
        let long = max(bounds.width, bounds.height), short = max(min(bounds.width, bounds.height), 1)
        return UIDevice.current.userInterfaceIdiom == .phone && long / short < 1.6
    }

    /// The device can show two-page spreads, so the setting for them is offered.
    static var showsSpreads: Bool { UIDevice.current.userInterfaceIdiom == .pad || isFoldablePhone }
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


/// The mid-chapter sheet (v4): reading mode, brightness, scale, background, crop borders and chapter jumps.
/// Everything else is one step deeper, on the same page as More > Reader. Each control writes straight to the
/// reader, so the pages update behind the sheet. Mode, scale, background and crop are kept for the series;
/// brightness is the app-wide value.
struct ReaderSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var mode: ReadingMode
    @Binding var brightness: Double
    @Binding var scale: ReaderScale
    @Binding var background: ReaderBackground
    @Binding var cropBorders: Bool
    /// The app's appearance, for the full page. `preferredColorScheme(nil)` does not undo the quick sheet's dark.
    var appScheme: ColorScheme = .light
    /// Named in the footer: the series, or the comic when it has none. Nil when nothing is saved (a streamed
    /// book with no series key), and the footer says so instead.
    var scopeTitle: String? = nil
    /// Why the mode shown was picked automatically (a genre, the page shapes); nil when it was picked by hand or saved.
    var autoExplanation: String? = nil
    var bookmarks: [Int] = []
    var jump: (Int) -> Void = { _ in }
    /// The series in reading order, for the All chapters list.
    var chapters: [ReaderChapterLink] = []
    var currentChapterID = ""
    var previousChapter: ReaderChapterLink? = nil
    var nextChapter: ReaderChapterLink? = nil
    var openChapter: (ReaderChapterLink, ChapterMotion) -> Void = { _, _ in }
    @State private var showAll = false
    @State private var showChapters = false
    @State private var height: CGFloat = 560

    private var expanded: Bool { showAll || showChapters }

    var body: some View {
        NavigationStack {
            ReaderQuickSettings(
                mode: $mode,
                brightness: $brightness,
                scale: $scale,
                background: $background,
                cropBorders: $cropBorders,
                scopeTitle: scopeTitle,
                autoExplanation: autoExplanation,
                previousChapter: previousChapter,
                nextChapter: nextChapter,
                openChapter: { link, motion in
                    dismiss()
                    openChapter(link, motion)
                },
                showChapters: { showChapters = true },
                showAll: { showAll = true },
                done: { dismiss() }
            )
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .frame(maxHeight: .infinity, alignment: .top)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showAll) { allSettings }
            .navigationDestination(isPresented: $showChapters) { chapterList }
        }
        .presentationDetents(expanded ? [.large] : [.height(height)])
        // The system grabber, so the sheet drags and dismisses like every other iOS sheet. The full pages have a nav bar.
        .presentationDragIndicator(expanded ? .hidden : .visible)
        .presentationCornerRadius(32)
        .presentationBackground {
            if expanded {
                Theme.groupedBackground
            } else {
                Theme.readerSheetFill.background(.ultraThinMaterial)
            }
        }
        // The quick sheet is dark like the reader. The full pages follow the app appearance.
        .preferredColorScheme(expanded ? appScheme : .dark)
    }

    private var allSettings: some View {
        ReaderSettingsPage {
            if !bookmarks.isEmpty {
                Section {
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
        }
    }

    private var chapterList: some View {
        ReaderChapterListPage(chapters: chapters, currentID: currentChapterID) { link in
            let from = chapters.firstIndex(where: { $0.id == currentChapterID }) ?? 0
            let to = chapters.firstIndex(where: { $0.id == link.id }) ?? 0
            dismiss()
            openChapter(link, to < from ? .backward : .forward)
        }
    }
}

/// The sheet's content (under the system grabber): "Reading" with Done, four mode tiles, brightness, the Scale / Background /
/// Crop card, the chapter buttons, and the footer with "More settings".
struct ReaderQuickSettings: View {
    @Binding var mode: ReadingMode
    @Binding var brightness: Double
    @Binding var scale: ReaderScale
    @Binding var background: ReaderBackground
    @Binding var cropBorders: Bool
    @AppStorage(ReaderBackground.customColorKey) private var customBackground = ReaderBackground.defaultCustomHex
    var scopeTitle: String? = nil
    var autoExplanation: String? = nil
    var previousChapter: ReaderChapterLink? = nil
    var nextChapter: ReaderChapterLink? = nil
    var openChapter: (ReaderChapterLink, ChapterMotion) -> Void = { _, _ in }
    var showChapters: () -> Void = {}
    let showAll: () -> Void
    let done: () -> Void

    private var corner: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    var body: some View {
        VStack(spacing: 0) {
            // Room for the system drag indicator the sheet shows above this content.
            Color.clear.frame(height: 23)
                .accessibilityHidden(true)
            VStack(spacing: 18) {
                header
                VStack(alignment: .leading, spacing: 8) {
                    modeTiles
                    if let autoExplanation {
                        Text(autoExplanation)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.readerFootnote)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("reader-auto-mode-note")
                    }
                }
                brightnessRow
                card
                chapterRow
                footer
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        // Without `.contain` the identifier lands on every child and replaces their own, next-chapter included.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reader-quick-sheet")
    }

    private var header: some View {
        HStack {
            Text("Reading")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()
            Button(action: done) {
                Text("Done")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 4)
                    .frame(height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: 44)
    }

    private var modeTiles: some View {
        HStack(spacing: 8) {
            tile(.ltr, symbol: "arrow.right.square", title: "L → R", label: "Left to right")
            tile(.rtl, symbol: "arrow.left.square", title: "R → L", label: "Right to left")
            tile(.verticalPaged, symbol: "arrow.down.square", title: "Vertical", label: "Vertical")
            tile(.vertical, symbol: "rectangle.split.1x2", title: "Webtoon", label: "Webtoon")
        }
    }

    private func tile(_ choice: ReadingMode, symbol: String, title: String, label: String) -> some View {
        let selected = mode == choice
        let traits: AccessibilityTraits = selected ? [.isSelected] : []
        return Button {
            mode = choice
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 22))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(selected ? Color.white : Theme.readerSubtitle)
            .frame(maxWidth: .infinity)
            .frame(height: 76)
            .background(selected ? Theme.readerTileSelected : Theme.readerTile, in: corner)
            .overlay { corner.strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 1.5) }
            .contentShape(corner)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(traits)
    }

    private var brightnessRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "sun.min")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.readerFootnote)
                .accessibilityHidden(true)
            Slider(value: $brightness, in: 0.2...1) { Text("Brightness") }
                .tint(Theme.accent)
            Image(systemName: "sun.max")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white)
                .accessibilityHidden(true)
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            cardRow("Scale") { segmented }
            hairline
            cardRow("Background") { swatches }
            hairline
            cardRow("Crop borders") {
                Toggle(isOn: $cropBorders) { Text("Crop borders") }
                    .labelsHidden()
                    .tint(Theme.accent)
            }
        }
        .background(Theme.readerTile, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func cardRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(.white)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            control()
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
    }

    private var hairline: some View {
        Rectangle()
            .fill(Theme.readerTrack)
            .frame(height: 0.5)
            .padding(.leading, 14)
    }

    private var segmented: some View {
        HStack(spacing: 0) {
            ForEach(ReaderScale.allCases, id: \.self) { choice in
                let selected = scale == choice
                let traits: AccessibilityTraits = selected ? [.isSelected] : []
                Button {
                    scale = choice
                } label: {
                    Text(choice.shortLabel)
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(
                            selected ? Theme.readerTrack : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(choice.label)
                .accessibilityAddTraits(traits)
            }
        }
        .padding(2)
        .background(Theme.readerSegmentTrack, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var swatches: some View {
        HStack(spacing: 6) {
            ForEach(ReaderBackground.allCases.filter { $0 != .custom }) { choice in
                let selected = background == choice
                let traits: AccessibilityTraits = selected ? [.isSelected] : []
                Button {
                    background = choice
                } label: {
                    Circle()
                        .fill(choice.color)
                        .overlay { Circle().strokeBorder(.white.opacity(0.2), lineWidth: 1) }
                        .padding(3)
                        .overlay { Circle().strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 3) }
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(choice.label) background")
                .accessibilityAddTraits(traits)
            }
            // Any color: picking one makes it the background.
            ColorPicker("Custom background", selection: Binding(
                get: { ReaderBackground.customBinding($customBackground).wrappedValue },
                set: {
                    ReaderBackground.customBinding($customBackground).wrappedValue = $0
                    background = .custom
                }
            ), supportsOpacity: false)
            .labelsHidden()
            .padding(3)
            .overlay { Circle().strokeBorder(background == .custom ? Theme.accent : Color.clear, lineWidth: 3) }
            .frame(width: 32, height: 32)
        }
    }

    /// "‹ Ch. 111" · "All chapters" · "Ch. 113 ›", the middle one 1.3× as wide. An end with no neighbor is dimmed.
    private var chapterRow: some View {
        GeometryReader { geo in
            let side = max(0, (geo.size.width - 16) / 3.3)
            HStack(spacing: 8) {
                chapterButton(previousChapter, placeholder: "Previous", leading: true, identifier: "previous-chapter", motion: .backward)
                    .frame(width: side)
                Button(action: showChapters) {
                    chapterLabel { Text("All chapters") }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                chapterButton(nextChapter, placeholder: "Next", leading: false, identifier: "next-chapter", motion: .forward)
                    .frame(width: side)
            }
        }
        .frame(height: 48)
    }

    private func chapterButton(
        _ link: ReaderChapterLink?, placeholder: String, leading: Bool, identifier: String, motion: ChapterMotion
    ) -> some View {
        Button {
            if let link { openChapter(link, motion) }
        } label: {
            chapterLabel {
                HStack(spacing: 4) {
                    if leading { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)) }
                    Text(link.map { ChapterNavigation.barLabel($0.title) } ?? placeholder)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if !leading { Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)) }
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(link == nil)
        .opacity(link == nil ? 0.4 : 1)
        .accessibilityLabel(leading ? "Previous chapter" : "Next chapter")
        .accessibilityValue(link.map { ChapterNavigation.displayTitle($0.title) } ?? "None")
        .accessibilityIdentifier(identifier)
    }

    private func chapterLabel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(Theme.readerTile, in: corner)
            .contentShape(corner)
    }

    private var footer: some View {
        HStack {
            Text(scopeTitle.map { "Saved for \($0) only" } ?? "Not saved for this book")
                .font(.system(size: 13))
                .foregroundStyle(Theme.readerFootnote)
                .lineLimit(1)
            Spacer(minLength: 12)
            Button(action: showAll) {
                Text("More settings")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.accent)
                    .frame(height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// Every chapter of the series, oldest first, with the open one ticked. Tapping one opens it in the reader.
struct ReaderChapterListPage: View {
    let chapters: [ReaderChapterLink]
    let currentID: String
    let open: (ReaderChapterLink) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            List(chapters) { link in
                let current = link.id == currentID
                let traits: AccessibilityTraits = current ? [.isSelected] : []
                Button {
                    open(link)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ChapterNavigation.displayTitle(link.title))
                                .foregroundStyle(Color.primary)
                            if let detail = detail(link) {
                                Text(detail)
                                    .font(.footnote)
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                        Spacer()
                        if current {
                            Image(systemName: "checkmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .id(link.id)
                .accessibilityLabel(ChapterNavigation.displayTitle(link.title))
                .accessibilityValue(detail(link) ?? "")
                .accessibilityAddTraits(traits)
                .listRowBackground(Theme.groupedRow)
            }
            .themedList()
            .onAppear { proxy.scrollTo(currentID, anchor: .center) }
        }
        .navigationTitle("Chapters")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func detail(_ link: ReaderChapterLink) -> String? {
        let parts = [link.pageCount > 0 ? "\(link.pageCount) pages" : nil, link.dateText].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Mode and direction rows for the defaults page, written through the single `ReadingMode?` value.
/// A strip keeps the last paged direction for this visit so switching back does not invent a new one.
struct ReaderLayoutPicker: View {
    @Binding var mode: ReadingMode?
    var allowsAutomatic: Bool
    /// Direction last used for paged reading during this visit. Nil until the reader leaves paged mode.
    @State private var rememberedLTR: Bool?

    private enum Layout: Hashable { case automatic, paged, vertical, webtoon }

    private var layout: Layout {
        switch mode {
        case .vertical: .webtoon
        case .verticalPaged: .vertical
        case .ltr, .rtl: .paged
        case nil: allowsAutomatic ? .automatic : .paged
        }
    }

    private var directionLTR: Bool {
        switch mode {
        case .ltr: true
        case .rtl: false
        case .vertical, .verticalPaged, nil: rememberedLTR ?? false
        }
    }

    private var layouts: [Layout] {
        allowsAutomatic ? [.automatic, .paged, .vertical, .webtoon] : [.paged, .vertical, .webtoon]
    }

    private func label(_ layout: Layout) -> String {
        switch layout {
        case .automatic: "Automatic"
        case .paged: "Paged"
        case .vertical: "Vertical"
        case .webtoon: "Webtoon"
        }
    }

    private func label(ltr: Bool) -> String { ltr ? "Left to right" : "Right to left" }

    var body: some View {
        ReaderMenuRow(title: "Mode", selection: layoutBinding, options: layouts) { label($0) }
        ReaderMenuRow(title: "Direction", selection: directionBinding, options: [false, true]) { label(ltr: $0) }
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
                case .vertical, .webtoon:
                    if rememberedLTR == nil { rememberedLTR = mode == .ltr }
                    mode = choice == .webtoon ? .vertical : .verticalPaged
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
                // A control can write its current value when it appears. That must not
                // turn a strip into paged reading. A different value is the reader choosing a direction.
                if (mode?.isVertical ?? true), ltr == shown { return }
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
    @AppStorage(ReaderBackground.customColorKey) private var customBackground = ReaderBackground.defaultCustomHex
    @AppStorage(PageLayoutSettings.cropBordersKey) private var cropBorders = false
    @AppStorage(PageJoin.enabledKey) private var joinPages = true
    @AppStorage(ReaderDisplaySettings.keepAwakeKey) private var keepAwake = true
    @AppStorage(ReaderDisplaySettings.spreadsKey) private var spreads = true
    @AppStorage(NightLight.enabledKey) private var nightLight = false
    @AppStorage(NightLight.warmthKey) private var warmth = NightLight.defaultWarmth

    var body: some View {
        ThemedList {
            Section {
                ReaderLayoutPicker(
                    mode: Binding(
                        get: { ReadingMode(rawValue: defaultModeRaw) },
                        set: { defaultModeRaw = $0?.rawValue ?? "auto" }
                    ),
                    allowsAutomatic: true
                )
                ReaderMenuRow(title: "Scale", selection: $scale, options: ReaderScale.allCases) { $0.label }
                ReaderMenuRow(title: "Tap zones", selection: $tapLayout, options: ReaderTapLayout.allCases) { $0.label }
                ReaderMenuRow(title: "Side padding", selection: $sidePadding, options: PageLayoutSettings.sidePaddingOptions) { "\($0)%" }
                ReaderMenuRow(title: "Background", selection: $background, options: ReaderBackground.allCases) { $0.label }
                if background == .custom {
                    ColorPicker("Custom color", selection: ReaderBackground.customBinding($customBackground), supportsOpacity: false)
                }
                Toggle("Crop borders", isOn: $cropBorders)
                Toggle("Join split pages", isOn: $joinPages)
                Toggle("Keep screen on", isOn: $keepAwake)
                if ReaderDevice.showsSpreads {
                    Toggle("Two-page spreads in landscape", isOn: $spreads)
                }
            } header: {
                ListHeader("Defaults for new series")
            } footer: {
                Text("Automatic goes by each series' genres, language and page shapes: manhwa and webtoons scroll, manga reads right to left, comics left to right. Scale, crop borders and Join split pages apply to paged reading.")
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
