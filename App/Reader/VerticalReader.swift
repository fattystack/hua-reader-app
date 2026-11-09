import ReaderCore
import SwiftUI

struct VerticalReader: View {
    let pages: [StoredPage]
    /// One per page; nil shows a placeholder until the page is in, then the image loads when the URL arrives.
    let urls: [URL?]
    @Binding var page: Int
    var seekToken: Int
    var background: Color
    /// Resolved night light for this comic or series. The wash sits on the page image.
    var nightLight = false
    var warmth = NightLight.defaultWarmth
    /// Vertical mode: each page fitted to the screen and the strip snaps one page at a time.
    /// Off, it is the webtoon strip: every page as wide as the screen, scrolling freely.
    var paged = false
    /// Percent of the screen width left empty on each side of the strip.
    @AppStorage(PageLayoutSettings.sidePaddingKey) private var sidePadding = 0
    @AppStorage(ReaderTapLayout.key) private var tapLayoutRaw = ReaderTapLayout.sides.rawValue
    @Environment(\.displayScale) private var displayScale
    var onCenterTap: () -> Void
    /// The finished/next cards and pull ring. Nil leaves the strip as it was.
    var chapterEnd: ChapterTransitionModel? = nil
    var onNextChapter: () -> Void = {}
    /// The sizes the stack is laid out with. Trails `pages` so a size change above the current page can be
    /// compensated: pages above are re-measured as they download, and growing them would otherwise shift
    /// what is on screen and report an earlier page.
    @State private var laidOut: [StoredPage] = []
    @State private var frames = PageFrames()
    /// Where the current page sat before pages above it changed height; cleared once the scroll view is put back.
    @State private var hold: Hold?
    @State private var holdToken = 0
    /// False until the strip has scrolled to the page it opened on. The first layout puts the top of the strip on screen,
    /// and reporting that would turn `page` back to the first page before the scroll to the saved one runs: the scroll
    /// then went to the first page too, and the reader saved it over the page that was left off at.
    @State private var landed = false
    /// Accessibility next and previous. The tap catcher scrolls when the token changes.
    @State private var nudgeToken = 0
    @State private var nudgeForward = true
    /// System-rubber-banded overscroll past the end, in points.
    @State private var overscroll: CGFloat = 0
    @State private var viewport: CGFloat = 1
    @State private var armed = false
    /// Stays true from arming until the finger lifts or the pull is gone; keeps the arrow enlarged.
    @State private var held = false
    @State private var popToken = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true

    private var pullProgress: CGFloat { ChapterPull.progress(overscroll: overscroll, viewport: viewport) }

    private struct Hold {
        var index: Int
        /// How far the viewport top is into the page; the marker sits there so a `.top`-style scroll lands exactly.
        var offset: CGFloat
        var anchor: UnitPoint
    }

    private var shown: [StoredPage] { laidOut.count == pages.count ? laidOut : pages }

    /// Starts decoding the next few pages, at the box each will be drawn with, so a fling lands on pages that are
    /// ready instead of placeholders. The lazy stack only starts a page's decode once it builds the row.
    private func decodeAhead(of current: Int, size: CGSize) {
        let width = size.width * (1 - CGFloat(sidePadding) / 50)
        let box = DecodeBox(width: Double(width * displayScale), height: paged ? Double(size.height * displayScale) : nil)
        let ahead = urls.indices.filter { $0 > current && $0 <= current + 3 }.compactMap { urls[$0] }
        guard !ahead.isEmpty else { return }
        PageImageCache.shared.preload(ahead, box: box)
    }

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { index, stored in
                            let width = geo.size.width * (1 - CGFloat(sidePadding) / 50)
                            let height = paged ? geo.size.height : displayHeight(stored, width: width)
                            FileImage(
                                url: urls[index],
                                // The strip shows each page at the full width, so its height is left open:
                                // a long webtoon page keeps its width instead of shrinking to a long-side cap.
                                box: DecodeBox(
                                    width: Double(width * displayScale),
                                    height: paged ? Double(height * displayScale) : nil
                                ),
                                contentMode: .fit,
                                releasesOffscreen: true
                            )
                                .frame(width: width, height: height)
                                .overlay { NightLightOverlay(enabled: nightLight, warmth: warmth) }
                                .background(alignmentReader(index: index))
                                .overlay(alignment: .top) { marker(index: index) }
                                .id(index)
                                .accessibilityLabel("Page \(index + 1) of \(pages.count)")
                        }
                        if let chapterEnd {
                            VerticalChapterEnd(
                                model: chapterEnd,
                                progress: chapterEnd.next == nil ? 0 : pullProgress,
                                armed: armed,
                                held: held,
                                popToken: popToken,
                                reduceMotion: reduceMotion
                            )
                        }
                    }
                    .background(alignment: .topLeading) {
                        VerticalPageTapCatcher(
                            nudgeToken: nudgeToken, nudgeForward: nudgeForward, layout: ReaderTapLayout(rawValue: tapLayoutRaw) ?? .sides,
                            advance: paged ? 1 : ReaderTapZones.verticalAdvanceFraction, onMenu: onCenterTap
                        )
                            .frame(width: 1, height: 1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.always, axes: .vertical)
                .scrollTargetBehavior(StripTargetBehavior(paged: paged))
                .coordinateSpace(name: "vertical-reader")
                .modifier(VerticalPull(overscroll: $overscroll, viewport: $viewport, onSample: notePull, onRelease: releasePull))
                .onPreferenceChange(PageMinYKey.self) { tops in
                    frames.tops = tops
                    // Layout is mid-compensation: the shifted tops are not where the reader is.
                    guard hold == nil else { return }
                    let marker = geo.size.height / 3
                    let current = tops.filter { $0.value <= marker }.map(\.key).max() ?? 0
                    guard landed else {
                        // Still on the way to the opening page; arriving there is what lets later scrolls report.
                        if current == page { landed = true }
                        return
                    }
                    if current != page { page = current }
                }
                .onChange(of: pages, initial: true) { _, new in adopt(new, viewport: geo.size.height) }
                .onChange(of: page, initial: true) { _, current in decodeAhead(of: current, size: geo.size) }
                // Streamed pages arrive after the strip opens or jumps; the ones just ahead are decoded as they land.
                .onChange(of: urls) { _, _ in decodeAhead(of: page, size: geo.size) }
                .task(id: seekToken) {
                    proxy.scrollTo(page, anchor: .top)
                    // A page the strip can't bring to the top (the last ones, when they are shorter than the screen) never
                    // reports as the opening page, so reporting starts anyway once the scroll has had time to land.
                    // A seek that replaces this one (or the strip going away) cancels the wait, and leaves reporting off.
                    guard !landed, (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
                    landed = true
                }
                .task(id: holdToken) {
                    guard let hold else { return }
                    proxy.scrollTo(markerID(hold.index), anchor: hold.anchor)
                    self.hold = nil
                }
            }
        }
        .background(background)
        .sensoryFeedback(.impact(weight: .light), trigger: armed) { old, new in
            hapticsEnabled && !old && new
        }
        .accessibilityAction(named: Text("Reader settings")) { onCenterTap() }
        .accessibilityAction(named: Text("Next")) {
            nudgeForward = true
            nudgeToken += 1
        }
        .accessibilityAction(named: Text("Previous")) {
            nudgeForward = false
            nudgeToken += 1
        }
    }

    /// Ring progress follows the finger. Crossing 80pt of damped travel arms the release; it does not load.
    private func notePull(over: CGFloat, height: CGFloat) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if height > 1 { viewport = height }
            let next = max(0, over)
            if overscroll != next { overscroll = next }
            let nowArmed = chapterEnd?.next != nil && ChapterPull.offset(overscroll: next, viewport: viewport) >= ChapterPull.threshold - 0.5
            if nowArmed != armed {
                armed = nowArmed
                if nowArmed { popToken += 1 }
            }
            let nowHeld = ChapterPull.isHeld(held, armed: nowArmed, overscroll: next)
            if nowHeld != held { held = nowHeld }
        }
    }

    /// Finger up. Armed loads the next chapter; a short pull lets the scroll view spring back and the ring empties.
    private func releasePull() {
        held = false
        guard armed, chapterEnd?.next != nil else { return }
        armed = false
        withAnimation(ChapterMotionStyle.animation(reduceMotion: reduceMotion)) {
            onNextChapter()
        }
    }

    /// Takes new sizes into the layout. When a page above the current one changed, remembers where the current
    /// page's top is so the scroll view can be put back there after the stack reflows.
    private func adopt(_ new: [StoredPage], viewport: CGFloat) {
        defer { laidOut = new }
        guard laidOut.count == new.count, hold == nil, page < new.count, let top = frames.tops[page] else { return }
        guard (0..<page).contains(where: { laidOut[$0] != new[$0] }) else { return }
        hold = Hold(index: page, offset: max(0, -top), anchor: UnitPoint(x: 0, y: max(0, top) / max(viewport, 1)))
        holdToken += 1
    }

    private func markerID(_ index: Int) -> String { "marker-\(index)" }

    /// A 1pt line inside the page that a compensating scroll aligns to the viewport top.
    private func marker(index: Int) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: hold?.index == index ? hold?.offset ?? 0 : 0)
            Color.clear.frame(height: 1).id(markerID(index))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func displayHeight(_ page: StoredPage, width: CGFloat) -> CGFloat {
        guard page.width > 0 else { return width * 1.4 }
        return width * CGFloat(page.height) / CGFloat(page.width)
    }

    private func alignmentReader(index: Int) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: PageMinYKey.self,
                value: [index: proxy.frame(in: .named("vertical-reader")).minY]
            )
        }
    }
}

/// The paged strip snaps to whole pages, which are exactly one viewport tall; the webtoon strip scrolls freely.
/// One type for both, so switching mode does not rebuild the scroll view.
private struct StripTargetBehavior: ScrollTargetBehavior {
    var paged: Bool

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard paged else { return }
        PagingScrollTargetBehavior().updateTarget(&target, context: context)
    }
}

/// The last reported page tops, kept outside view state so scrolling does not re-render the stack.
private final class PageFrames {
    var tops: [Int: CGFloat] = [:]
}

/// Reports overscroll past the bottom edge. iOS 18; earlier releases keep the cards without the pull.
private struct VerticalPull: ViewModifier {
    @Binding var overscroll: CGFloat
    @Binding var viewport: CGFloat
    var onSample: (CGFloat, CGFloat) -> Void
    var onRelease: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.modifier(VerticalPullIOS18(overscroll: $overscroll, viewport: $viewport, onSample: onSample, onRelease: onRelease))
        } else {
            content
        }
    }
}

@available(iOS 18, *)
private struct VerticalPullIOS18: ViewModifier {
    @Binding var overscroll: CGFloat
    @Binding var viewport: CGFloat
    var onSample: (CGFloat, CGFloat) -> Void
    var onRelease: () -> Void

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                guard geo.contentSize.height > 1 else { return 0 }
                // Clamped here, so ordinary scrolling reports a steady 0 and the action runs only past the end, not every frame.
                return max(0, geo.contentOffset.y + geo.containerSize.height - geo.contentInsets.bottom - geo.contentSize.height)
            } action: { _, over in
                onSample(over, viewport)
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, height in
                onSample(overscroll, height)
            }
            .onScrollPhaseChange { old, new in
                guard old == .interacting, new != .interacting else { return }
                onRelease()
            }
    }
}

private struct PageMinYKey: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}
