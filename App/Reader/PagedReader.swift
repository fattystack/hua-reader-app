import ReaderCore
import SwiftUI
import UIKit

/// Horizontal pager. Right-to-left places page 0 on the right, so a swipe to
/// the right moves forward, the same way a printed manga turns.
/// `perSlot` is 2 for iPad landscape spreads: each slot shows two pages side by side.
struct PagedReader: UIViewRepresentable {
    /// How each page sits in its slot. Changing it rebuilds the slots.
    struct Fit: Equatable {
        var scale = ReaderScale.fitScreen
        /// Empty space on each side, as a fraction of the slot width.
        var padding: CGFloat = 0
        var crop = false
    }

    let urls: [URL]
    let rtl: Bool
    let perSlot: Int
    /// One page's drawing space in pixels; pages decode to it.
    let box: DecodeBox
    let background: UIColor
    /// Multiply opacity of the amber wash. Zero hides it. The wash is fitted to each page image, not the letterbox.
    var nightLightOpacity: Double = 0
    var nightLightMultiplies: Bool = true
    /// Resolved for this series by the caller: the sheet's choice, else the Settings default.
    var scale = ReaderScale.fitScreen
    var crop = false
    @AppStorage(PageLayoutSettings.sidePaddingKey) private var sidePadding = 0
    @AppStorage(ReaderTapLayout.key) private var tapLayoutRaw = ReaderTapLayout.sides.rawValue
    @Binding var page: Int
    var onCenterTap: () -> Void
    /// A leading slot that offers the previous chapter. Off unless the caller has one.
    var showsPrevious = false
    /// A trailing slot for the finished / next card, including "No next chapter".
    var showsNext = false
    var transition = ChapterTransitionModel.empty
    var edge: Binding<ChapterEdge?> = .constant(nil)
    /// A further swipe or tap past the transition card.
    var onCommit: (ChapterEdge) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PagingScrollView {
        let view = PagingScrollView()
        let coordinator = context.coordinator
        view.onPageSettled = { newPage in
            coordinator.pageSettled(newPage)
        }
        view.onEdge = { edge in
            coordinator.edgeChanged(edge)
        }
        view.onCommit = { edge in
            coordinator.parent.onCommit(edge)
        }
        view.onCenterTap = {
            coordinator.parent.onCenterTap()
        }
        return view
    }

    func updateUIView(_ view: PagingScrollView, context: Context) {
        context.coordinator.parent = self
        view.box = box
        view.backgroundColor = background
        view.tapLayout = ReaderTapLayout(rawValue: tapLayoutRaw) ?? .sides
        let fit = Fit(scale: scale, padding: CGFloat(sidePadding) / 100, crop: crop)
        view.setPages(urls, rtl: rtl, perSlot: perSlot, fit: fit, background: background)
        view.applyNightLight(opacity: CGFloat(nightLightOpacity), multiplies: nightLightMultiplies)
        view.setEdges(leading: showsPrevious, trailing: showsNext)
        view.setTransition(transition)
        if let edge = edge.wrappedValue {
            if view.edge(at: view.currentContent) != edge {
                view.scrollTo(edge: edge, animated: false)
            }
        } else if view.currentSlot != view.slot(of: page) || view.edge(at: view.currentContent) != nil {
            // Settling on a transition slot updates currentContent and leaves currentSlot on the page,
            // so clearing `edge` has to scroll off the card explicitly.
            view.scrollTo(page: page, animated: false)
        }
    }

    @MainActor
    final class Coordinator {
        var parent: PagedReader
        init(_ parent: PagedReader) { self.parent = parent }

        func pageSettled(_ newPage: Int) {
            guard parent.page != newPage else { return }
            parent.page = newPage
        }

        func edgeChanged(_ edge: ChapterEdge?) {
            guard parent.edge.wrappedValue != edge else { return }
            parent.edge.wrappedValue = edge
        }
    }
}

@MainActor
final class PagingScrollView: UIScrollView, UIScrollViewDelegate {
    var onPageSettled: (@MainActor (Int) -> Void)?
    var onCenterTap: (@MainActor () -> Void)?
    var onEdge: (@MainActor (ChapterEdge?) -> Void)?
    var onCommit: (@MainActor (ChapterEdge) -> Void)?
    var box = DecodeBox.square(4096)
    var tapLayout = ReaderTapLayout.sides
    private(set) var currentSlot = 0
    private(set) var currentContent = 0
    private var rtl = false
    private var perSlot = 1
    private var fit = PagedReader.Fit()
    private var leading = false
    private var trailing = false
    private var pageURLs: [URL] = []
    private var slotViews: [ZoomingPageView] = []
    private var ignoreScroll = false
    private var appliedWidth: CGFloat = 0
    private var nightLightOpacity: CGFloat = 0
    private var nightLightMultiplies = true
    private var transitionModel = ChapterTransitionModel.empty
    private var dragStartedOn: ChapterEdge?
    private let tapFilter = CoastingTapFilter()
    private let leadingSlot = UIView()
    private let trailingSlot = UIView()
    private let leadingHost = UIHostingController(rootView: ChapterTransitionPage(edge: .previous, model: .empty))
    private let trailingHost = UIHostingController(rootView: ChapterTransitionPage(edge: .next, model: .empty))

    override init(frame: CGRect) {
        super.init(frame: frame)
        isPagingEnabled = true
        bounces = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        decelerationRate = .fast
        contentInsetAdjustmentBehavior = .never
        delaysContentTouches = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        delegate = self
        install(leadingHost, in: leadingSlot)
        install(trailingHost, in: trailingSlot)
        leadingSlot.isHidden = true
        trailingSlot.isHidden = true
        addSubview(leadingSlot)
        addSubview(trailingSlot)

        // Tap zones and double-tap zoom live here, on the pager, so one recognizer sees every touch.
        // Which zone does what comes from ReaderTapZones and the reader's tap layout.
        // The pager stays scrollable while a page is zoomed: UIKit hands a drag to the pager once the zoomed
        // page reaches its edge, the way Photos does, so the reader is never stuck on a zoomed page.
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
        singleTap.require(toFail: doubleTap)
        tapFilter.isCoasting = { [weak self] in
            guard let self else { return false }
            return self.isDecelerating || self.slotViews.contains(where: \.isDecelerating)
        }
        singleTap.delegate = tapFilter
        addGestureRecognizer(doubleTap)
        addGestureRecognizer(singleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var slotCount: Int { slotViews.count }
    private var contentCount: Int { (leading ? 1 : 0) + slotViews.count + (trailing ? 1 : 0) }

    func slot(of page: Int) -> Int {
        PageSlots(count: pageURLs.count, perSlot: perSlot).slot(of: page)
    }

    func edge(at content: Int) -> ChapterEdge? {
        if leading, content == 0 { return .previous }
        if trailing, content == contentCount - 1 { return .next }
        return nil
    }

    func setPages(_ urls: [URL], rtl: Bool, perSlot: Int, fit: PagedReader.Fit, background: UIColor) {
        let changed = urls != pageURLs || rtl != self.rtl || perSlot != self.perSlot || fit != self.fit
        slotViews.forEach { $0.backgroundColor = background }
        guard changed else { return }
        let page = currentSlot * self.perSlot
        self.rtl = rtl
        self.perSlot = perSlot
        self.fit = fit
        pageURLs = urls
        slotViews.forEach { $0.removeFromSuperview() }
        slotViews = stride(from: 0, to: urls.count, by: perSlot).map { start in
            let slot = ZoomingPageView(urls: Array(urls[start..<min(start + perSlot, urls.count)]), rtl: rtl, fit: fit)
            slot.backgroundColor = background
            addSubview(slot)
            return slot
        }
        currentSlot = min(page / perSlot, max(0, slotViews.count - 1))
        currentContent = contentSlot(forPage: currentSlot)
        appliedWidth = 0
        applyNightLight(opacity: nightLightOpacity, multiplies: nightLightMultiplies)
        setNeedsLayout()
    }

    func setEdges(leading: Bool, trailing: Bool) {
        guard leading != self.leading || trailing != self.trailing else { return }
        self.leading = leading
        self.trailing = trailing
        leadingSlot.isHidden = !leading
        trailingSlot.isHidden = !trailing
        currentContent = contentSlot(forPage: currentSlot)
        appliedWidth = 0
        setNeedsLayout()
    }

    func setTransition(_ model: ChapterTransitionModel) {
        guard model != transitionModel else { return }
        transitionModel = model
        leadingHost.rootView = ChapterTransitionPage(edge: .previous, model: model)
        trailingHost.rootView = ChapterTransitionPage(edge: .next, model: model)
    }

    func scrollTo(page: Int, animated: Bool) {
        guard slotCount > 0 else { return }
        currentSlot = slot(of: page)
        scrollToContent(contentSlot(forPage: currentSlot), animated: animated)
    }

    func scrollTo(edge: ChapterEdge, animated: Bool) {
        let index = edge == .previous ? 0 : max(0, contentCount - 1)
        scrollToContent(index, animated: animated)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutSlots()
        guard bounds.width > 1 else { return }
        if abs(appliedWidth - bounds.width) > 0.5 {
            appliedWidth = bounds.width
            ignoreScroll = true
            contentOffset = offsetForContent(currentContent)
            ignoreScroll = false
            refreshImages()
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !ignoreScroll, bounds.width > 1, contentCount > 0 else { return }
        let settled = contentSlotForOffset()
        guard settled != currentContent else { return }
        currentContent = settled
        if let pageSlot = pageSlot(for: settled) {
            currentSlot = pageSlot
            // The slot's last page, so the final spread reports the final page (as `step` does).
            onPageSettled?(PageSlots(count: pageURLs.count, perSlot: perSlot).settledPage(slot: pageSlot))
            onEdge?(nil)
            for (index, view) in slotViews.enumerated() where index != pageSlot {
                view.resetZoom()
            }
            refreshImages()
        } else if let edge = edge(at: settled) {
            onEdge?(edge)
            slotViews.forEach { $0.resetZoom() }
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        ignoreScroll = false
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        dragStartedOn = edge(at: currentContent)
    }

    /// A swipe that starts on the transition card and passes the end loads the neighbor. A swipe onto the card does not.
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        let started = dragStartedOn
        dragStartedOn = nil
        guard let started, bounds.width > 1 else { return }
        let extra = visualOverscroll()
        if started == .next, extra > 50 { onCommit?(.next) }
        if started == .previous, extra < -50 { onCommit?(.previous) }
    }

    private func layoutSlots() {
        let width = bounds.width
        let height = bounds.height
        guard width > 1, height > 1 else { return }
        contentSize = CGSize(width: width * CGFloat(max(contentCount, 1)), height: height)
        for (index, view) in slotViews.enumerated() {
            place(view, content: contentSlot(forPage: index), width: width, height: height)
        }
        if leading { place(leadingSlot, content: 0, width: width, height: height) }
        if trailing { place(trailingSlot, content: contentCount - 1, width: width, height: height) }
        leadingHost.view.frame = leadingSlot.bounds
        trailingHost.view.frame = trailingSlot.bounds
    }

    private func place(_ view: UIView, content: Int, width: CGFloat, height: CGFloat) {
        let visual = rtl ? (contentCount - 1 - content) : content
        view.frame = CGRect(x: CGFloat(visual) * width, y: 0, width: width, height: height)
    }

    private func offsetForContent(_ content: Int) -> CGPoint {
        let count = max(contentCount, 1)
        let visual = rtl ? (count - 1 - content) : content
        return CGPoint(x: CGFloat(visual) * bounds.width, y: 0)
    }

    private func contentSlotForOffset() -> Int {
        let width = bounds.width
        guard width > 1, contentCount > 0 else { return 0 }
        let visual = min(max(0, Int((contentOffset.x / width).rounded())), contentCount - 1)
        return rtl ? (contentCount - 1 - visual) : visual
    }

    private func contentSlot(forPage slot: Int) -> Int { slot + (leading ? 1 : 0) }

    private func pageSlot(for content: Int) -> Int? {
        let start = leading ? 1 : 0
        let end = start + slotViews.count
        guard content >= start, content < end else { return nil }
        return content - start
    }

    /// How far the finger pulled past the last slot (positive) or before the first (negative), in reading order.
    private func visualOverscroll() -> CGFloat {
        let width = bounds.width
        let maxX = width * CGFloat(max(contentCount - 1, 0))
        let visual = rtl ? (maxX - contentOffset.x) : contentOffset.x
        if visual < 0 { return visual }
        if visual > maxX { return visual - maxX }
        return 0
    }

    private func scrollToContent(_ content: Int, animated: Bool) {
        guard contentCount > 0 else { return }
        currentContent = min(max(0, content), contentCount - 1)
        if let pageSlot = pageSlot(for: currentContent) { currentSlot = pageSlot }
        guard bounds.width > 1 else { return }
        ignoreScroll = true
        setContentOffset(offsetForContent(currentContent), animated: animated)
        if !animated { ignoreScroll = false }
        refreshImages()
    }

    private func install(_ host: UIHostingController<ChapterTransitionPage>, in slot: UIView) {
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        host.safeAreaRegions = []
        slot.backgroundColor = .black
        slot.clipsToBounds = true
        slot.addSubview(host.view)
    }

    @objc private func handleSingleTap(_ gesture: UITapGestureRecognizer) {
        let width = bounds.width
        guard width > 1 else { return }
        // Position relative to the visible screen, not the scrolled content.
        let location = gesture.location(in: self)
        let mode: ReadingMode = rtl ? .rtl : .ltr
        // shortcut: in Fit width a tap turns the page even when a tall page has more below; scroll first if readers ask.
        let action = ReaderTapZones.action(
            xFraction: (location.x - contentOffset.x) / width,
            yFraction: location.y / max(1, bounds.height),
            mode: mode,
            layout: tapLayout,
            zoomed: slotViews.contains(where: \.isZoomed)
        )
        if let delta = ReaderTapZones.visualStep(for: action, mode: mode) {
            step(visualDelta: delta)
        } else {
            onCenterTap?()
        }
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard let pageSlot = pageSlot(for: currentContent), slotViews.indices.contains(pageSlot) else { return }
        let view = slotViews[pageSlot]
        view.toggleZoom(at: gesture.location(in: view))
    }

    private func step(visualDelta: Int) {
        guard contentCount > 0 else { return }
        let visual = rtl ? (contentCount - 1 - currentContent) : currentContent
        let nextVisual = visual + visualDelta
        guard nextVisual >= 0, nextVisual < contentCount else {
            if visualDelta > 0, edge(at: currentContent) == .next { onCommit?(.next) }
            if visualDelta < 0, edge(at: currentContent) == .previous { onCommit?(.previous) }
            return
        }
        let next = rtl ? (contentCount - 1 - nextVisual) : nextVisual
        scrollToContent(next, animated: true)
        if let pageSlot = pageSlot(for: next) {
            currentSlot = pageSlot
            onPageSettled?(PageSlots(count: pageURLs.count, perSlot: perSlot).settledPage(slot: pageSlot))
            onEdge?(nil)
        } else if let edge = edge(at: next) {
            onEdge?(edge)
        }
    }

    func applyNightLight(opacity: CGFloat, multiplies: Bool) {
        nightLightOpacity = opacity
        nightLightMultiplies = multiplies
        slotViews.forEach { $0.applyNightLight(opacity: opacity, multiplies: multiplies) }
    }

    /// Current slot plus the next three are decoded; the rest are released.
    private func refreshImages() {
        for (index, view) in slotViews.enumerated() {
            if index >= currentSlot - 1, index <= currentSlot + 3 {
                view.loadIfNeeded(box: box)
            } else {
                view.unload()
            }
        }
    }
}

/// A tap that lands while a flick is still coasting only stops it, as in any iOS scroll view; it does not also turn the page.
/// Checked at touch-down: by touch-up the scroll view has already stopped and no longer reports decelerating.
@MainActor
private final class CoastingTapFilter: NSObject, UIGestureRecognizerDelegate {
    var isCoasting: () -> Bool = { false }
    private var startedWhileCoasting = false

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        startedWhileCoasting = isCoasting()
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        !startedWhileCoasting
    }
}

/// One slot: a single page, or two pages side by side, zoomable as a unit.
@MainActor
final class ZoomingPageView: UIScrollView, UIScrollViewDelegate {
    let urls: [URL]
    private let rtl: Bool
    private let fit: PagedReader.Fit
    private let content = UIView()
    private let imageViews: [UIImageView]
    private var loading: Set<Int> = []
    private var generation = 0
    private var box = DecodeBox.square(0)
    /// The box each page's screen-sized image was decoded for; nil until it is in.
    private var decoded: [DecodeBox?]
    /// Showing (or decoding) the zoom-sized images.
    private var sharp = false
    /// Fit width made the page taller than the slot, so it scrolls at 1x.
    private var tall = false

    var isZoomed: Bool { zoomScale > 1.01 }

    init(urls: [URL], rtl: Bool, fit: PagedReader.Fit = PagedReader.Fit()) {
        self.urls = urls
        self.rtl = rtl
        self.fit = fit
        imageViews = urls.map { _ in FitImageView(frame: .zero) }
        decoded = urls.map { _ in nil }
        super.init(frame: .zero)
        minimumZoomScale = 1
        maximumZoomScale = 2.5
        bouncesZoom = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        delaysContentTouches = false
        isScrollEnabled = false
        panGestureRecognizer.isEnabled = false
        delegate = self
        addSubview(content)
        // Two-page spreads read in page order: right to left in manga mode.
        for view in (rtl ? imageViews.reversed() : imageViews) { content.addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard zoomScale <= 1.01 else { return }
        let inset = bounds.width * fit.padding
        let cell = (bounds.width - inset * 2) / CGFloat(max(1, imageViews.count))
        // Fit width: each page as wide as its cell, so a tall page runs past the slot and scrolls.
        // Original: one page pixel per screen pixel, never enlarged; a page wider than the cell fits the width.
        let heights = content.subviews.map { view -> CGFloat in
            guard fit.scale != .fitScreen, let size = (view as? UIImageView)?.image?.size, size.width > 0, size.height > 0 else {
                return bounds.height
            }
            switch fit.scale {
            case .fitScreen:
                return bounds.height
            case .fitWidth:
                return cell * size.height / size.width
            case .original:
                let width = min(cell, size.width / max(1, traitCollection.displayScale))
                return width * size.height / size.width
            }
        }
        let height = max(bounds.height, heights.max() ?? 0)
        content.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
        contentSize = content.frame.size
        for (position, view) in content.subviews.enumerated() {
            let pageHeight = heights[position]
            view.frame = CGRect(x: inset + cell * CGFloat(position), y: (height - pageHeight) / 2, width: cell, height: pageHeight)
        }
        tall = height > bounds.height + 0.5
        isScrollEnabled = tall
        panGestureRecognizer.isEnabled = tall
    }

    func applyNightLight(opacity: CGFloat, multiplies: Bool) {
        for case let image as FitImageView in imageViews {
            image.applyNightLight(opacity: opacity, multiplies: multiplies)
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let zoomed = isZoomed
        isScrollEnabled = zoomed || tall
        panGestureRecognizer.isEnabled = zoomed || tall
        if zoomed { loadSharp() } else { dropSharp() }
    }

    func loadIfNeeded(maxPixel: CGFloat) {
        loadIfNeeded(box: .square(Double(maxPixel)))
    }

    func loadIfNeeded(box: DecodeBox) {
        if box != self.box {
            // The slot changed size (rotation, spreads). The old decode stays up until the new one lands.
            self.box = box
            generation += 1
            loading.removeAll()
            // That also cancelled any zoom decode; ask again at the new size below.
            sharp = false
        }
        defer { if isZoomed { loadSharp() } }
        for (index, url) in urls.enumerated() where decoded[index] != box && !loading.contains(index) {
            if let cached = PageImageCache.shared.image(for: url, box: box, crop: fit.crop) {
                decoded[index] = box
                if !sharp { imageViews[index].image = cached }
                setNeedsLayout()
                continue
            }
            loading.insert(index)
            let token = generation
            let crop = fit.crop
            Task {
                let loaded = await Task.detached(priority: .userInitiated) {
                    PageDecoder.load(url: url, box: box, crop: crop)
                }.value
                guard token == generation else { return }
                loading.remove(index)
                guard let image = loaded?.image else { return }
                PageImageCache.shared.store(image, for: url, box: box, crop: crop)
                decoded[index] = box
                // Zoomed in, the zoom decode is sharper; keep it. dropSharp picks this one up from the cache.
                if !sharp || imageViews[index].image == nil {
                    imageViews[index].image = image
                    setNeedsLayout()
                }
            }
        }
    }

    /// Zoomed past 1x: decode again at the full zoom size (never above the page's own pixels), so text stays crisp.
    private func loadSharp() {
        let zoomBox = box.scaled(Double(maximumZoomScale))
        // Original mode already shows the page's own pixels; a zoom decode would be the same image.
        guard !sharp, zoomBox != box else { return }
        sharp = true
        let token = generation
        let crop = fit.crop
        for (index, url) in urls.enumerated() {
            Task {
                let loaded = await Task.detached(priority: .userInitiated) {
                    PageDecoder.load(url: url, box: zoomBox, crop: crop)
                }.value
                guard token == generation, sharp, let image = loaded?.image else { return }
                imageViews[index].image = image
            }
        }
    }

    /// Back at 1x: return to the cached screen-sized images so slots don't hold full-size bitmaps.
    private func dropSharp() {
        guard sharp else { return }
        sharp = false
        for (index, url) in urls.enumerated() {
            if let cached = PageImageCache.shared.image(for: url, box: box, crop: fit.crop) {
                imageViews[index].image = cached
            }
        }
    }

    func unload() {
        generation += 1
        sharp = false
        loading.removeAll()
        decoded = urls.map { _ in nil }
        imageViews.forEach { $0.image = nil }
        resetZoom()
    }

    func resetZoom() {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: false)
        }
        contentOffset = .zero
        isScrollEnabled = tall
        panGestureRecognizer.isEnabled = tall
    }

    func toggleZoom(at point: CGPoint) {
        if isZoomed {
            setZoomScale(1, animated: true)
            return
        }
        let scale: CGFloat = 2.5
        let width = bounds.width / scale
        let height = bounds.height / scale
        zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height), animated: true)
    }
}

/// Aspect-fit page image with the night-light wash fitted to the drawn image, not the letterbox.
@MainActor
fileprivate final class FitImageView: UIImageView {
    private let nightLight = UIView()
    private var nightOpacity: CGFloat = 0
    private var nightMultiplies = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentMode = .scaleAspectFit
        // Mipmapped when shrunk (spread zoom-out, rotation), so fine lines and screentone don't shimmer.
        layer.minificationFilter = .trilinear
        isUserInteractionEnabled = false
        nightLight.isUserInteractionEnabled = false
        nightLight.isAccessibilityElement = false
        nightLight.backgroundColor = .clear
        nightLight.isHidden = true
        addSubview(nightLight)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var image: UIImage? {
        didSet { setNeedsLayout() }
    }

    func applyNightLight(opacity: CGFloat, multiplies: Bool) {
        nightOpacity = opacity
        nightMultiplies = multiplies
        let shown = opacity > 0
        nightLight.isHidden = !shown
        nightLight.backgroundColor = UIColor(
            red: NightLight.red, green: NightLight.green, blue: NightLight.blue, alpha: opacity
        )
        nightLight.layer.compositingFilter = multiplies ? "multiplyBlendMode" : nil
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        nightLight.frame = fittedImageFrame
    }

    /// The rect `scaleAspectFit` uses for `image` inside `bounds`. Empty until a page is decoded.
    private var fittedImageFrame: CGRect {
        guard let image, image.size.width > 0, image.size.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }
}
