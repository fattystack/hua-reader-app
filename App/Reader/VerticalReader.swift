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
    @Environment(\.displayScale) private var displayScale
    var onCenterTap: () -> Void
    /// The sizes the stack is laid out with. Trails `pages` so a size change above the current page can be
    /// compensated: pages above are re-measured as they download, and growing them would otherwise shift
    /// what is on screen and report an earlier page.
    @State private var laidOut: [StoredPage] = []
    @State private var frames = PageFrames()
    /// Where the current page sat before pages above it changed height; cleared once the scroll view is put back.
    @State private var hold: Hold?
    @State private var holdToken = 0
    /// Accessibility next and previous. The tap catcher scrolls when the token changes.
    @State private var nudgeToken = 0
    @State private var nudgeForward = true

    private struct Hold {
        var index: Int
        /// How far the viewport top is into the page; the marker sits there so a `.top`-style scroll lands exactly.
        var offset: CGFloat
        var anchor: UnitPoint
    }

    private var shown: [StoredPage] { laidOut.count == pages.count ? laidOut : pages }

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { index, stored in
                            let height = displayHeight(stored, width: geo.size.width)
                            FileImage(
                                url: urls[index],
                                maxPixel: min(8192, max(geo.size.width, height) * displayScale),
                                contentMode: .fit
                            )
                                .frame(width: geo.size.width, height: height)
                                .overlay { NightLightOverlay(enabled: nightLight, warmth: warmth) }
                                .background(alignmentReader(index: index))
                                .overlay(alignment: .top) { marker(index: index) }
                                .id(index)
                                .accessibilityLabel("Page \(index + 1) of \(pages.count)")
                        }
                    }
                    .background(alignment: .topLeading) {
                        VerticalPageTapCatcher(nudgeToken: nudgeToken, nudgeForward: nudgeForward, onMenu: onCenterTap)
                            .frame(width: 1, height: 1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .scrollIndicators(.hidden)
                .coordinateSpace(name: "vertical-reader")
                .onPreferenceChange(PageMinYKey.self) { tops in
                    frames.tops = tops
                    // Layout is mid-compensation: the shifted tops are not where the reader is.
                    guard hold == nil else { return }
                    let marker = geo.size.height / 3
                    let current = tops.filter { $0.value <= marker }.map(\.key).max() ?? 0
                    if current != page { page = current }
                }
                .onChange(of: pages, initial: true) { _, new in adopt(new, viewport: geo.size.height) }
                .task(id: seekToken) {
                    proxy.scrollTo(page, anchor: .top)
                }
                .task(id: holdToken) {
                    guard let hold else { return }
                    proxy.scrollTo(markerID(hold.index), anchor: hold.anchor)
                    self.hold = nil
                }
            }
        }
        .background(background)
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

/// The last reported page tops, kept outside view state so scrolling does not re-render the stack.
private final class PageFrames {
    var tops: [Int: CGFloat] = [:]
}

private struct PageMinYKey: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}
