import SwiftUI
import UIKit

/// Horizontal pager. Right-to-left places page 0 on the right, so a swipe to
/// the right moves forward, the same way a printed manga turns.
struct PagedReader: UIViewRepresentable {
    let urls: [URL]
    let rtl: Bool
    let maxPixel: CGFloat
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
        view.setPages(urls, rtl: rtl)
        if view.currentPage != page {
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
    private(set) var currentPage = 0
    private var rtl = false
    private var pageURLs: [URL] = []
    private var pageViews: [ZoomingPageView] = []
    private var ignoreScroll = false
    private var appliedWidth: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isPagingEnabled = true
        bounces = true
        backgroundColor = .black
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        decelerationRate = .fast
        contentInsetAdjustmentBehavior = .never
        delaysContentTouches = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var pageCount: Int { pageViews.count }

    func setPages(_ urls: [URL], rtl: Bool) {
        let changed = urls != pageURLs || rtl != self.rtl
        self.rtl = rtl
        guard changed else { return }
        pageURLs = urls
        pageViews.forEach { $0.removeFromSuperview() }
        pageViews = urls.map { url in
            let page = ZoomingPageView(url: url)
            page.onTap = { @MainActor [weak self] visibleX in
                self?.handleTap(visibleX: visibleX)
            }
            page.onZoomed = { @MainActor [weak self] _ in
                guard let self else { return }
                self.isScrollEnabled = !self.pageViews.contains(where: \.isZoomed)
            }
            addSubview(page)
            return page
        }
        appliedWidth = 0
        setNeedsLayout()
    }

    func scrollTo(page: Int, animated: Bool) {
        guard pageCount > 0 else { return }
        currentPage = min(max(0, page), pageCount - 1)
        guard bounds.width > 1 else { return }
        let offset = offsetFor(page: currentPage)
        ignoreScroll = true
        setContentOffset(offset, animated: animated)
        if !animated { ignoreScroll = false }
        refreshImages()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutPages()
        guard bounds.width > 1 else { return }
        if abs(appliedWidth - bounds.width) > 0.5 {
            appliedWidth = bounds.width
            ignoreScroll = true
            contentOffset = offsetFor(page: currentPage)
            ignoreScroll = false
            refreshImages()
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !ignoreScroll, bounds.width > 1, pageCount > 0 else { return }
        let settled = pageForOffset()
        guard settled != currentPage else { return }
        currentPage = settled
        onPageSettled?(settled)
        for (index, page) in pageViews.enumerated() where index != settled {
            page.resetZoom()
        }
        refreshImages()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        ignoreScroll = false
    }

    private func layoutPages() {
        let width = bounds.width
        let height = bounds.height
        guard width > 1, height > 1 else { return }
        contentSize = CGSize(width: width * CGFloat(pageCount), height: height)
        for (index, page) in pageViews.enumerated() {
            let visual = rtl ? (pageCount - 1 - index) : index
            page.frame = CGRect(x: CGFloat(visual) * width, y: 0, width: width, height: height)
        }
    }

    private func offsetFor(page: Int) -> CGPoint {
        let visual = rtl ? (pageCount - 1 - page) : page
        return CGPoint(x: CGFloat(visual) * bounds.width, y: 0)
    }

    private func pageForOffset() -> Int {
        let width = bounds.width
        guard width > 1, pageCount > 0 else { return 0 }
        let visual = Int((contentOffset.x / width).rounded())
        let clamped = min(max(0, visual), pageCount - 1)
        return rtl ? (pageCount - 1 - clamped) : clamped
    }

    private func handleTap(visibleX: CGFloat) {
        if pageViews.contains(where: \.isZoomed) {
            onCenterTap?()
            return
        }
        let width = bounds.width
        guard width > 1 else { return }
        if visibleX < width / 3 {
            step(visualDelta: -1)
        } else if visibleX > width * 2 / 3 {
            step(visualDelta: 1)
        } else {
            onCenterTap?()
        }
    }

    private func step(visualDelta: Int) {
        guard pageCount > 0 else { return }
        let visual = rtl ? (pageCount - 1 - currentPage) : currentPage
        let nextVisual = visual + visualDelta
        guard nextVisual >= 0, nextVisual < pageCount else { return }
        let nextPage = rtl ? (pageCount - 1 - nextVisual) : nextVisual
        scrollTo(page: nextPage, animated: true)
        onPageSettled?(nextPage)
    }

    private func refreshImages() {
        for (index, page) in pageViews.enumerated() {
            if abs(index - currentPage) <= 2 {
                page.loadIfNeeded(maxPixel: maxPixel)
            } else {
                page.unload()
            }
        }
    }
}

@MainActor
final class ZoomingPageView: UIScrollView, UIScrollViewDelegate {
    let url: URL
    var onTap: (@MainActor (CGFloat) -> Void)?
    var onZoomed: (@MainActor (Bool) -> Void)?
    private let imageView = UIImageView()
    private var loadToken: UUID?
    private var isLoading = false
    private let doubleTapRecognizer = UITapGestureRecognizer()
    private let singleTapRecognizer = UITapGestureRecognizer()

    var isZoomed: Bool { zoomScale > 1.01 }

    init(url: URL) {
        self.url = url
        super.init(frame: .zero)
        backgroundColor = .black
        minimumZoomScale = 1
        maximumZoomScale = 4
        bouncesZoom = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        delaysContentTouches = false
        isScrollEnabled = false
        delegate = self
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)

        doubleTapRecognizer.numberOfTapsRequired = 2
        doubleTapRecognizer.addTarget(self, action: #selector(handleDoubleTap(_:)))
        singleTapRecognizer.numberOfTapsRequired = 1
        singleTapRecognizer.require(toFail: doubleTapRecognizer)
        singleTapRecognizer.addTarget(self, action: #selector(handleSingleTap(_:)))
        addGestureRecognizer(doubleTapRecognizer)
        addGestureRecognizer(singleTapRecognizer)
        panGestureRecognizer.isEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale <= 1.01 {
            imageView.frame = bounds
            contentSize = bounds.size
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let zoomed = isZoomed
        isScrollEnabled = zoomed
        panGestureRecognizer.isEnabled = zoomed
        onZoomed?(zoomed)
    }

    func loadIfNeeded(maxPixel: CGFloat) {
        guard imageView.image == nil, !isLoading else { return }
        isLoading = true
        let token = UUID()
        loadToken = token
        let url = self.url
        Task {
            let loaded = await Task.detached {
                PageDecoder.load(url: url, maxPixel: maxPixel)
            }.value
            guard loadToken == token else { return }
            isLoading = false
            imageView.image = loaded?.image
        }
    }

    func unload() {
        loadToken = UUID()
        isLoading = false
        imageView.image = nil
        resetZoom()
    }

    func resetZoom() {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: false)
        }
        isScrollEnabled = false
        panGestureRecognizer.isEnabled = false
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        if isZoomed {
            setZoomScale(1, animated: true)
            return
        }
        let scale: CGFloat = 2.5
        let width = bounds.width / scale
        let height = bounds.height / scale
        let point = gesture.location(in: imageView)
        zoom(
            to: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height),
            animated: true
        )
    }

    @objc private func handleSingleTap(_ gesture: UITapGestureRecognizer) {
        guard let window else { return }
        var host: UIView? = self
        while let current = host, !(current is PagingScrollView) {
            host = current.superview
        }
        guard let pager = host else { return }
        let windowX = gesture.location(in: window).x
        let originX = pager.convert(CGPoint.zero, to: window).x
        onTap?(windowX - originX)
    }
}
