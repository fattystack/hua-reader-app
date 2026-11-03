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
    /// The pages on screen as runs of `urls`: one each, or the pieces of a page a source cut up, joined (`PageJoin`).
    /// Nil is one page per URL. `page` stays a URL index either way.
    var groups: [Range<Int>]? = nil
    /// Changed when more page files have arrived, so slots that found their file missing look again.
    var revision = 0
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
        view.onSwipeEnded = { [weak view] in
            guard let view else { return }
            coordinator.parent.sync(view)
        }
        return view
    }

    func updateUIView(_ view: PagingScrollView, context: Context) {
        context.coordinator.parent = self
        view.box = box
        view.setBackground(background)
        view.tapLayout = ReaderTapLayout(rawValue: tapLayoutRaw) ?? .sides
        let fit = Fit(scale: scale, padding: CGFloat(sidePadding) / 100, crop: crop)
        view.setPages(urls, groups: groups ?? PageJoin.single(count: urls.count), rtl: rtl, perSlot: perSlot, fit: fit)
        view.applyNightLight(opacity: CGFloat(nightLightOpacity), multiplies: nightLightMultiplies)
        view.setEdges(leading: showsPrevious, trailing: showsNext)
        view.setTransition(transition)
        view.setRevision(revision)
        // Mid-swipe the pager is ahead of `page` and `edge`, which it reports once the swipe ends. A change the reader
        // made meanwhile (a chapter opened by pulling past the card) is applied then, from the bindings as they are.
        if view.isSwiping {
            view.needsSync = true
            return
        }
        sync(view)
    }

    /// Puts the pager on the reader's page, or on its chapter card.
    func sync(_ view: PagingScrollView) {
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
    /// A swipe settled while the reader had asked for a page or card (`needsSync`); put the pager where it asked.
    var onSwipeEnded: (@MainActor () -> Void)?
    var needsSync = false
    var box = DecodeBox.square(4096)
    var tapLayout = ReaderTapLayout.sides
    private(set) var currentSlot = 0
    private(set) var currentContent = 0
    private var rtl = false
    private var fit = PagedReader.Fit()
    private var leading = false
    private var trailing = false
    private var pageURLs: [URL] = []
    /// Which pages each slot holds. Page numbers in and out are URL indexes.
    private var slots = PageSlots(count: 0, perSlot: 1)
    private var slotViews: [ZoomingPageView] = []
    /// Joins that changed while the pager was moving, put in once it is still, so slots never shift under a finger.
    private var pending: Pages?
    private var ignoreScroll = false
    private var appliedWidth: CGFloat = 0
    /// What the slots were last placed for. A scroll view lays itself out on every frame it scrolls; the slots only
    /// move when this changes.
    private var placement: Placement?
    private var slotBackground: UIColor?
    private var revision = 0
    private var nightLightOpacity: CGFloat = 0
    private var nightLightMultiplies = true
    private var transitionModel = ChapterTransitionModel.empty
    private var dragStartedOn: ChapterEdge?
    /// The finger's speed in reading order as it lifted, in points per millisecond (forward is positive).
    private var releaseVelocity: CGFloat = 0
    /// The visual slot the finger started on, which a release turns from.
    private var dragStartVisual = 0
    /// Easing onto the page a slow release chose; reports wait for it like they wait for a flick to coast.
    private var settling = false
    /// A swipe moved onto another page or card that the reader hasn't been told about yet.
    private var unreported = false
    private let tapFilter = CoastingTapFilter()
    private let swipeGuard = HorizontalSwipeGuard()
    private let leadingSlot = UIView()
    private let trailingSlot = UIView()
    private let leadingHost = UIHostingController(rootView: ChapterTransitionPage(edge: .previous, model: .empty))
    private let trailingHost = UIHostingController(rootView: ChapterTransitionPage(edge: .next, model: .empty))

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Paging is done in `scrollViewWillEndDragging`: UIKit's own paging wants a long drag or a hard flick.
        isPagingEnabled = false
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
        swipeGuard.install(on: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var slotCount: Int { slotViews.count }
    private var contentCount: Int { (leading ? 1 : 0) + slotViews.count + (trailing ? 1 : 0) }

    /// What the slots hold.
    private struct Pages {
        var urls: [URL]
        var groups: [Range<Int>]
        var rtl: Bool
        var perSlot: Int
        var fit: PagedReader.Fit
    }

    private struct Placement: Equatable {
        var size: CGSize
        var slots: Int
        var leading: Bool
        var trailing: Bool
        var rtl: Bool
    }

    func slot(of page: Int) -> Int {
        slots.slot(of: page)
    }

    func edge(at content: Int) -> ChapterEdge? {
        if leading, content == 0 { return .previous }
        if trailing, content == contentCount - 1 { return .next }
        return nil
    }

    func setBackground(_ color: UIColor) {
        guard color != slotBackground else { return }
        slotBackground = color
        backgroundColor = color
        slotViews.forEach { $0.backgroundColor = color }
    }

    func setPages(_ urls: [URL], groups requested: [Range<Int>], rtl: Bool, perSlot: Int, fit: PagedReader.Fit) {
        // Groups that don't cover the pages (a caller out of step) fall back to one page each rather than index past the end.
        let covers = requested.first?.lowerBound == 0 && requested.last?.upperBound == urls.count
        let groups = covers ? requested : PageJoin.single(count: urls.count)
        let next = Pages(urls: urls, groups: groups, rtl: rtl, perSlot: max(1, perSlot), fit: fit)
        let samePages = urls == pageURLs && next.rtl == self.rtl && next.perSlot == slots.perSlot && fit == self.fit
        guard !samePages || groups != slots.groups else {
            pending = nil
            return
        }
        // Only the joins changed, as sizes arrive while a chapter downloads: wait until the pager is still.
        if samePages, isMoving {
            pending = next
            return
        }
        pending = nil
        apply(next)
    }

    /// A finger on the pager, a flick coasting, or a page turn animating.
    private var isMoving: Bool { isTracking || isDragging || isDecelerating || ignoreScroll || settling }

    /// A finger on the pager or a swipe still easing onto its page. The page on screen is only reported once this
    /// ends, so a swipe doesn't redraw the whole reader (counter, chrome, joins) while it is animating.
    var isSwiping: Bool { isTracking || isDragging || isDecelerating || settling }

    private func apply(_ next: Pages) {
        // The page on screen stays on screen: the page this slot reported (its last), which is what the `page` binding
        // holds, so the next update finds the pager already there. A chapter card on screen stays on screen too.
        let shown = slots.settledPage(slot: currentSlot)
        let card = edge(at: currentContent)
        let old = slotViews
        // Slots whose pages are unchanged are kept with their images, so a join elsewhere doesn't flash the page on screen.
        var spare: [[[URL]]: [ZoomingPageView]] = [:]
        if next.rtl == rtl, next.fit == fit {
            for view in old { spare[view.pages, default: []].append(view) }
        }
        // Another chapter: whatever the last swipe moved onto belonged to the old one.
        if next.urls != pageURLs { unreported = false }
        rtl = next.rtl
        fit = next.fit
        pageURLs = next.urls
        slots = PageSlots(groups: next.groups, perSlot: next.perSlot)
        let layout = slots
        slotViews = (0..<layout.slotCount).map { slot in
            let pages = layout.groupIndexes(inSlot: slot).map { Array(next.urls[layout.groups[$0]]) }
            if let kept = spare[pages]?.popLast() { return kept }
            let view = ZoomingPageView(pages: pages, rtl: next.rtl, fit: next.fit)
            view.backgroundColor = slotBackground
            view.applyNightLight(opacity: nightLightOpacity, multiplies: nightLightMultiplies)
            addSubview(view)
            return view
        }
        // Every old slot not kept goes, with its images: a new direction or fit keeps none.
        let kept = Set(slotViews.map { ObjectIdentifier($0) })
        for view in old where !kept.contains(ObjectIdentifier(view)) { view.removeFromSuperview() }
        currentSlot = slots.slot(of: shown)
        switch card {
        case .previous?: currentContent = 0
        case .next?: currentContent = max(0, contentCount - 1)
        case nil: currentContent = contentSlot(forPage: currentSlot)
        }
        placement = nil
        appliedWidth = 0
        setNeedsLayout()
    }

    /// Puts in joins held back while the pager moved. Checked on the next turn of the main actor, once UIKit has
    /// cleared its dragging and decelerating flags.
    private func applyPendingWhenStill() {
        guard pending != nil else { return }
        Task { [weak self] in
            guard let self, let next = self.pending, !self.isMoving else { return }
            self.pending = nil
            self.apply(next)
        }
    }

    /// Slots that found their page file missing try again; the others already have their image.
    func setRevision(_ value: Int) {
        guard value != revision else { return }
        revision = value
        refreshImages()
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
        let wanted = Placement(size: bounds.size, slots: slotViews.count, leading: leading, trailing: trailing, rtl: rtl)
        if wanted != placement, bounds.width > 1, bounds.height > 1 {
            placement = wanted
            layoutSlots()
        }
        guard bounds.width > 1 else { return }
        if abs(appliedWidth - bounds.width) > 0.5 {
            appliedWidth = bounds.width
            // Setting the offset outright cancels an ease onto a page without UIKit reporting its end.
            let wasSettling = settling
            settling = false
            ignoreScroll = true
            contentOffset = offsetForContent(currentContent)
            ignoreScroll = false
            refreshImages()
            if wasSettling { swipeEnded() }
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !ignoreScroll, bounds.width > 1, contentCount > 0 else { return }
        let settled = contentSlotForOffset()
        guard settled != currentContent else { return }
        currentContent = settled
        if let pageSlot = pageSlot(for: settled) {
            currentSlot = pageSlot
            resetZoom(except: pageSlot)
            refreshImages()
        } else {
            resetZoom(except: nil)
        }
        unreported = true
        if !isSwiping { reportSettled() }
    }

    /// Tells the reader which page or chapter card a swipe ended on. Only once per move, so a bounce on the chapter
    /// card after it opened the next chapter doesn't report the card again.
    private func reportSettled() {
        guard unreported else { return }
        unreported = false
        if let pageSlot = pageSlot(for: currentContent) {
            // The slot's last page, so the final spread reports the final page (as `step` does).
            onPageSettled?(slots.settledPage(slot: pageSlot))
            onEdge?(nil)
        } else if let edge = edge(at: currentContent) {
            onEdge?(edge)
        }
    }

    /// Only slots left zoomed in or scrolled down need it, and a long chapter has hundreds of slots.
    private func resetZoom(except kept: Int?) {
        for (index, view) in slotViews.enumerated() where index != kept && view.isMoved {
            view.resetZoom()
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        let wasSettling = settling
        settling = false
        ignoreScroll = false
        if wasSettling {
            swipeEnded()
        } else {
            applyPendingWhenStill()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        swipeEnded()
    }

    /// A swipe came to rest: report where it landed, then apply what the reader asked for while it moved.
    private func swipeEnded() {
        reportSettled()
        if needsSync {
            needsSync = false
            onSwipeEnded?()
        }
        applyPendingWhenStill()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // A drag that catches a tap's page turn mid-animation stops it without UIKit reporting the animation's end,
        // which would leave scrolling ignored and the pager's idea of where it is stuck.
        settling = false
        if ignoreScroll {
            ignoreScroll = false
            scrollViewDidScroll(self)
        }
        dragStartedOn = edge(at: currentContent)
        dragStartVisual = rtl ? (contentCount - 1 - currentContent) : currentContent
        releaseVelocity = 0
    }

    /// Picks the page a swipe lands on. A flick turns one page whichever way it goes; a slow drag turns once it has
    /// moved a fifth of the screen. UIKit's paging wanted half the screen or a hard flick, which felt stiff.
    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        // UIKit reports how fast the offset moves: reading forward raises it in left-to-right and lowers it in right-to-left.
        releaseVelocity = rtl ? -velocity.x : velocity.x
        let width = bounds.width
        guard width > 1, contentCount > 0 else { return }
        let position = contentOffset.x / width
        let start = CGFloat(dragStartVisual)
        let flick: CGFloat = 0.25
        var target: CGFloat
        if velocity.x > flick {
            target = floor(position) + 1
        } else if velocity.x < -flick {
            target = ceil(position) - 1
        } else if position >= start {
            target = floor(position - 0.2) + 1
        } else {
            target = ceil(position + 0.2) - 1
        }
        // One page per swipe, and never past the ends.
        target = min(max(target, start - 1), start + 1)
        target = min(max(target, 0), CGFloat(contentCount - 1))
        let offset = CGPoint(x: target * width, y: 0)
        if abs(velocity.x) < 0.05, abs(offset.x - contentOffset.x) > 0.5 {
            // With no speed to coast on UIKit jumps straight to a new target; ease there instead.
            targetContentOffset.pointee = contentOffset
            settling = true
            Task { [weak self] in
                guard let self, self.settling else { return }
                self.setContentOffset(offset, animated: true)
            }
        } else {
            targetContentOffset.pointee = offset
        }
    }

    /// A swipe that starts on the transition card and passes the end loads the neighbor. A swipe onto the card does not.
    /// The rubber band halves a pull and more as it stretches, so a quick flick barely moves the card: a short pull
    /// counts when it is a flick, and a slow drag needs a longer one.
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate, !settling { swipeEnded() }
        let started = dragStartedOn
        let velocity = releaseVelocity
        dragStartedOn = nil
        releaseVelocity = 0
        guard let started, bounds.width > 1 else { return }
        let extra = visualOverscroll()
        let pull: CGFloat = 40
        let flick: CGFloat = 0.4
        if started == .next, extra > pull || (extra > 8 && velocity > flick) { onCommit?(.next) }
        if started == .previous, extra < -pull || (extra < -8 && velocity < -flick) { onCommit?(.previous) }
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
        let target = offsetForContent(currentContent)
        // An animated scroll to where the pager already is never reports its end, which would leave scrolling ignored.
        let animates = animated && target != contentOffset
        ignoreScroll = true
        setContentOffset(target, animated: animates)
        if !animates { ignoreScroll = false }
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
            onPageSettled?(slots.settledPage(slot: pageSlot))
            onEdge?(nil)
        } else if let edge = edge(at: next) {
            onEdge?(edge)
        }
    }

    /// Called on every redraw of the reader, which a page turn causes; the slots are only touched when the wash changes.
    /// New slots get it as they are made.
    func applyNightLight(opacity: CGFloat, multiplies: Bool) {
        guard opacity != nightLightOpacity || multiplies != nightLightMultiplies else { return }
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

/// Keeps a sideways swipe from closing the reader. Opened from the series page, the reader is a zoom presentation,
/// and its swipe-to-close pan takes over a drag the pager can't scroll any further: a swipe past the chapter-end card,
/// or back from the first page, closed the reader instead of bouncing. This pan watches the pager's touches and makes
/// every pan above the pager wait for it. It only begins on a mostly horizontal drag, so a swipe down still closes.
@MainActor
private final class HorizontalSwipeGuard: NSObject, UIGestureRecognizerDelegate {
    private let pan = UIPanGestureRecognizer()

    func install(on view: UIView) {
        pan.cancelsTouchesInView = false
        pan.delaysTouchesBegan = false
        pan.delaysTouchesEnded = false
        pan.delegate = self
        view.addGestureRecognizer(pan)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let velocity = pan.velocity(in: pan.view)
        return abs(velocity.x) > abs(velocity.y)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }

    /// Drags on views above the pager (the presentation's swipe to close is a private class) wait for this one to fail.
    /// The pager's own pans, the pages' zoom pans, and taps are left alone.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        guard !(other is UITapGestureRecognizer), !(other is UILongPressGestureRecognizer),
              let mine = pan.view, let theirs = other.view, theirs !== mine else { return false }
        return mine.isDescendant(of: theirs)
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
    /// The pages side by side, each one image file or the pieces of a cut page drawn top to bottom as one.
    let pages: [[URL]]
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

    /// Zoomed in, or a tall page scrolled down: what `resetZoom` puts back.
    var isMoved: Bool { isZoomed || contentOffset != .zero }

    init(pages: [[URL]], rtl: Bool, fit: PagedReader.Fit = PagedReader.Fit()) {
        self.pages = pages
        self.rtl = rtl
        self.fit = fit
        imageViews = pages.map { _ in FitImageView(frame: .zero) }
        decoded = pages.map { _ in nil }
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
        for (index, page) in pages.enumerated() where decoded[index] != box && !loading.contains(index) {
            if let cached = PageImageCache.shared.image(for: page, box: box, crop: fit.crop) {
                decoded[index] = box
                if !sharp { imageViews[index].image = cached }
                setNeedsLayout()
                continue
            }
            loading.insert(index)
            let token = generation
            let crop = fit.crop
            Task {
                // Shared with prefetch: a page it is already decoding is not decoded a second time.
                let loaded = await PageImageCache.shared.decoded(page, box: box, crop: crop)
                guard token == generation else { return }
                loading.remove(index)
                guard let image = loaded?.image else { return }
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
        for (index, page) in pages.enumerated() {
            Task {
                let loaded = await Task.detached(priority: .userInitiated) {
                    PageDecoder.load(urls: page, box: zoomBox, crop: crop)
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
        for (index, page) in pages.enumerated() {
            if let cached = PageImageCache.shared.image(for: page, box: box, crop: fit.crop) {
                imageViews[index].image = cached
            }
        }
    }

    /// Every slot away from the page on screen is unloaded on each turn; one that holds nothing is left alone.
    func unload() {
        let holding = sharp || !loading.isEmpty || decoded.contains { $0 != nil } || imageViews.contains { $0.image != nil }
        guard holding else { return }
        generation += 1
        sharp = false
        loading.removeAll()
        decoded = pages.map { _ in nil }
        imageViews.forEach { $0.image = nil }
        resetZoom()
    }

    func resetZoom() {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: false)
        }
        if contentOffset != .zero { contentOffset = .zero }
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
