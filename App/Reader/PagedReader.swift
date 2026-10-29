import ReaderCore
import SwiftUI
import UIKit

/// Horizontal pager. Right-to-left places page 0 on the right, so a swipe to
/// the right moves forward, the same way a printed manga turns.
/// `perSlot` is 2 for iPad landscape spreads: each slot shows two pages side by side.
struct PagedReader: UIViewRepresentable {
    let urls: [URL]
    let rtl: Bool
    let perSlot: Int
    let maxPixel: CGFloat
    let background: UIColor
    /// Multiply opacity of the amber wash. Zero hides it. The wash is fitted to each page image, not the letterbox.
    var nightLightOpacity: Double = 0
    var nightLightMultiplies: Bool = true
    @Binding var page: Int
    var onCenterTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PagingScrollView {
        let view = PagingScrollView()
        let coordinator = context.coordinator
        view.onPageSettled = { newPage in
            coordinator.pageSettled(newPage)
        }
        view.onCenterTap = {
            coordinator.parent.onCenterTap()
        }
        return view
    }

    func updateUIView(_ view: PagingScrollView, context: Context) {
        context.coordinator.parent = self
        view.maxPixel = maxPixel
        view.backgroundColor = background
        view.setPages(urls, rtl: rtl, perSlot: perSlot, background: background)
        view.applyNightLight(opacity: CGFloat(nightLightOpacity), multiplies: nightLightMultiplies)
        if view.currentSlot != view.slot(of: page) {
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
    }
}

@MainActor
final class PagingScrollView: UIScrollView, UIScrollViewDelegate {
    var onPageSettled: (@MainActor (Int) -> Void)?
    var onCenterTap: (@MainActor () -> Void)?
    var maxPixel: CGFloat = 4096
    private(set) var currentSlot = 0
    private var rtl = false
    private var perSlot = 1
    private var pageURLs: [URL] = []
    private var slotViews: [ZoomingPageView] = []
    private var ignoreScroll = false
    private var appliedWidth: CGFloat = 0
    private var nightLightOpacity: CGFloat = 0
    private var nightLightMultiplies = true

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

        // Tap zones and double-tap zoom live here, on the pager, so one recognizer sees every touch.
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
        singleTap.require(toFail: doubleTap)
        addGestureRecognizer(doubleTap)
        addGestureRecognizer(singleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var slotCount: Int { slotViews.count }

    func slot(of page: Int) -> Int {
        PageSlots(count: pageURLs.count, perSlot: perSlot).slot(of: page)
    }

    func setPages(_ urls: [URL], rtl: Bool, perSlot: Int, background: UIColor) {
        let changed = urls != pageURLs || rtl != self.rtl || perSlot != self.perSlot
        slotViews.forEach { $0.backgroundColor = background }
        guard changed else { return }
        let page = currentSlot * self.perSlot
        self.rtl = rtl
        self.perSlot = perSlot
        pageURLs = urls
        slotViews.forEach { $0.removeFromSuperview() }
        slotViews = stride(from: 0, to: urls.count, by: perSlot).map { start in
            let slot = ZoomingPageView(urls: Array(urls[start..<min(start + perSlot, urls.count)]), rtl: rtl)
            slot.backgroundColor = background
            slot.onZoomed = { @MainActor [weak self] _ in
                guard let self else { return }
                self.isScrollEnabled = !self.slotViews.contains(where: \.isZoomed)
            }
            addSubview(slot)
            return slot
        }
        currentSlot = min(page / perSlot, max(0, slotViews.count - 1))
        appliedWidth = 0
        applyNightLight(opacity: nightLightOpacity, multiplies: nightLightMultiplies)
        setNeedsLayout()
    }

    func scrollTo(page: Int, animated: Bool) {
        guard slotCount > 0 else { return }
        currentSlot = slot(of: page)
        guard bounds.width > 1 else { return }
        ignoreScroll = true
        setContentOffset(offsetFor(slot: currentSlot), animated: animated)
        if !animated { ignoreScroll = false }
        refreshImages()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutSlots()
        guard bounds.width > 1 else { return }
        if abs(appliedWidth - bounds.width) > 0.5 {
            appliedWidth = bounds.width
            ignoreScroll = true
            contentOffset = offsetFor(slot: currentSlot)
            ignoreScroll = false
            refreshImages()
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !ignoreScroll, bounds.width > 1, slotCount > 0 else { return }
        let settled = slotForOffset()
        guard settled != currentSlot else { return }
        currentSlot = settled
        // The slot's last page, so the final spread reports the final page (as `step` does).
        onPageSettled?(PageSlots(count: pageURLs.count, perSlot: perSlot).settledPage(slot: settled))
        for (index, view) in slotViews.enumerated() where index != settled {
            view.resetZoom()
        }
        refreshImages()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        ignoreScroll = false
    }

    private func layoutSlots() {
        let width = bounds.width
        let height = bounds.height
        guard width > 1, height > 1 else { return }
        contentSize = CGSize(width: width * CGFloat(slotCount), height: height)
        for (index, view) in slotViews.enumerated() {
            let visual = rtl ? (slotCount - 1 - index) : index
            view.frame = CGRect(x: CGFloat(visual) * width, y: 0, width: width, height: height)
        }
    }

    private func offsetFor(slot: Int) -> CGPoint {
        let visual = rtl ? (slotCount - 1 - slot) : slot
        return CGPoint(x: CGFloat(visual) * bounds.width, y: 0)
    }

    private func slotForOffset() -> Int {
        let width = bounds.width
        guard width > 1, slotCount > 0 else { return 0 }
        let visual = min(max(0, Int((contentOffset.x / width).rounded())), slotCount - 1)
        return rtl ? (slotCount - 1 - visual) : visual
    }

    @objc private func handleSingleTap(_ gesture: UITapGestureRecognizer) {
        let width = bounds.width
        guard width > 1 else { return }
        // Position relative to the visible screen, not the scrolled content.
        let x = gesture.location(in: self).x - contentOffset.x
        let mode: ReadingMode = rtl ? .rtl : .ltr
        let action = ReaderTapZones.action(
            xFraction: x / width,
            mode: mode,
            zoomed: slotViews.contains(where: \.isZoomed)
        )
        if let delta = ReaderTapZones.visualStep(for: action, mode: mode) {
            step(visualDelta: delta)
        } else {
            onCenterTap?()
        }
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard slotViews.indices.contains(currentSlot) else { return }
        let view = slotViews[currentSlot]
        view.toggleZoom(at: gesture.location(in: view))
    }

    private func step(visualDelta: Int) {
        guard slotCount > 0 else { return }
        let visual = rtl ? (slotCount - 1 - currentSlot) : currentSlot
        let nextVisual = visual + visualDelta
        guard nextVisual >= 0, nextVisual < slotCount else { return }
        let nextSlot = rtl ? (slotCount - 1 - nextVisual) : nextVisual
        scrollTo(page: nextSlot * perSlot, animated: true)
        onPageSettled?(PageSlots(count: pageURLs.count, perSlot: perSlot).settledPage(slot: nextSlot))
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
                view.loadIfNeeded(maxPixel: maxPixel)
            } else {
                view.unload()
            }
        }
    }
}

/// One slot: a single page, or two pages side by side, zoomable as a unit.
@MainActor
final class ZoomingPageView: UIScrollView, UIScrollViewDelegate {
    let urls: [URL]
    var onZoomed: (@MainActor (Bool) -> Void)?
    private let rtl: Bool
    private let content = UIView()
    private let imageViews: [UIImageView]
    private var loading: Set<Int> = []
    private var generation = 0

    var isZoomed: Bool { zoomScale > 1.01 }

    init(urls: [URL], rtl: Bool) {
        self.urls = urls
        self.rtl = rtl
        imageViews = urls.map { _ in FitImageView(frame: .zero) }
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
        content.frame = bounds
        contentSize = bounds.size
        let cell = bounds.width / CGFloat(max(1, imageViews.count))
        for (position, view) in content.subviews.enumerated() {
            view.frame = CGRect(x: cell * CGFloat(position), y: 0, width: cell, height: bounds.height)
        }
    }

    func applyNightLight(opacity: CGFloat, multiplies: Bool) {
        for case let image as FitImageView in imageViews {
            image.applyNightLight(opacity: opacity, multiplies: multiplies)
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let zoomed = isZoomed
        isScrollEnabled = zoomed
        panGestureRecognizer.isEnabled = zoomed
        onZoomed?(zoomed)
    }

    func loadIfNeeded(maxPixel: CGFloat) {
        for (index, url) in urls.enumerated() where imageViews[index].image == nil && !loading.contains(index) {
            if let cached = PageImageCache.shared.image(for: url, maxPixel: maxPixel) {
                imageViews[index].image = cached
                continue
            }
            loading.insert(index)
            let token = generation
            Task {
                let loaded = await Task.detached(priority: .userInitiated) {
                    PageDecoder.load(url: url, maxPixel: maxPixel)
                }.value
                guard token == generation else { return }
                loading.remove(index)
                guard let image = loaded?.image else { return }
                PageImageCache.shared.store(image, for: url, maxPixel: maxPixel)
                imageViews[index].image = image
            }
        }
    }

    func unload() {
        generation += 1
        loading.removeAll()
        imageViews.forEach { $0.image = nil }
        resetZoom()
    }

    func resetZoom() {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: false)
        }
        isScrollEnabled = false
        panGestureRecognizer.isEnabled = false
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
