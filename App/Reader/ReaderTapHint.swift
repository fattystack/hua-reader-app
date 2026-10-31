import ReaderCore
import SwiftUI
import UIKit

/// The zone map shown the first time the reader opens: three dark zones with hairlines between them. A tap anywhere dismisses it.
struct ReaderTapZoneHint: View {
    let mode: ReadingMode
    let onDismiss: () -> Void
    @AppStorage(ReaderTapLayout.key) private var layoutRaw = ReaderTapLayout.sides.rawValue

    private var layout: ReaderTapLayout { ReaderTapLayout(rawValue: layoutRaw) ?? .sides }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(Array(ReaderTapZones.zones(for: mode, layout: layout).enumerated()), id: \.offset) { _, zone in
                    let width = geo.size.width * (zone.maxX - zone.minX)
                    let height = geo.size.height * (zone.maxY - zone.minY)
                    Color.black.opacity(0.7)
                        .overlay { Rectangle().strokeBorder(.white.opacity(0.15), lineWidth: 1) }
                        .overlay {
                            Text(zone.label)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(zone.action == .next ? Theme.accentFixed : .white)
                                .minimumScaleFactor(0.7)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                        }
                        .frame(width: width, height: height)
                        .position(
                            x: geo.size.width * (zone.minX + zone.maxX) / 2,
                            y: geo.size.height * (zone.minY + zone.maxY) / 2
                        )
                }
                VStack {
                    Spacer()
                    Text("Tap anywhere to close")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(.bottom, 12)
                }
                .safeAreaPadding(.bottom, 8)
                .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture(perform: onDismiss)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("reader-tap-hint")
        .accessibilityLabel(ReaderTapZones.hintSummary(mode: mode, layout: layout))
        .accessibilityHint("Closes the hint")
        .accessibilityAddTraits([.isButton, .isModal])
    }
}

/// Installs the shared tap zones on the vertical reader's scroll view.
/// The recognizer waits for the pan to fail, so a drag still scrolls, and it
/// yields to a pinch or a long-press so zoom and long-press keep the touch.
struct VerticalPageTapCatcher: UIViewRepresentable {
    var nudgeToken: Int
    var nudgeForward: Bool
    var layout = ReaderTapLayout.sides
    /// Fraction of the viewport one next or previous tap scrolls. A whole page in the paged strip.
    var advance = ReaderTapZones.verticalAdvanceFraction
    var onMenu: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        view.backgroundColor = .clear
        view.onMove = { [weak coordinator = context.coordinator] anchor in
            coordinator?.attach(from: anchor)
        }
        return view
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onMenu = onMenu
        coordinator.layout = layout
        coordinator.advance = advance
        coordinator.nudgeToken = nudgeToken
        coordinator.nudgeForward = nudgeForward
        coordinator.attach(from: uiView)
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onMenu: () -> Void = {}
        var layout = ReaderTapLayout.sides
        var advance = ReaderTapZones.verticalAdvanceFraction
        var nudgeToken = 0
        var nudgeForward = true
        private weak var scrollView: UIScrollView?
        private var tap: UITapGestureRecognizer?
        private var appliedNudge = 0
        private var startedWhileCoasting = false

        func attach(from anchor: UIView) {
            guard let scroll = anchor.enclosingScrollView() else { return }
            let installed = tap.map { recognizer in
                scroll.gestureRecognizers?.contains { $0 === recognizer } ?? false
            } ?? false
            if scroll !== scrollView || !installed {
                if let tap, let scrollView { scrollView.removeGestureRecognizer(tap) }
                let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
                tap.delegate = self
                tap.cancelsTouchesInView = false
                tap.delaysTouchesBegan = false
                tap.delaysTouchesEnded = false
                tap.require(toFail: scroll.panGestureRecognizer)
                for recognizer in scroll.gestureRecognizers ?? [] where Self.yields(to: recognizer) {
                    tap.require(toFail: recognizer)
                }
                scroll.addGestureRecognizer(tap)
                self.tap = tap
                scrollView = scroll
            }
            applyNudgeIfNeeded()
        }

        /// A tap on a strip that is still coasting only stops it, as in any iOS scroll view; it does not also turn or open the menu.
        /// Read at touch-down: by touch-up the scroll view has already stopped and no longer reports decelerating.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            startedWhileCoasting = (gestureRecognizer.view as? UIScrollView)?.isDecelerating ?? false
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            !startedWhileCoasting
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Only gestures on this scroll view. A long-press elsewhere must not swallow the tap.
            guard otherGestureRecognizer.view === gestureRecognizer.view else { return false }
            return Self.yields(to: otherGestureRecognizer)
        }

        private static func yields(to recognizer: UIGestureRecognizer) -> Bool {
            recognizer is UILongPressGestureRecognizer || recognizer is UIPinchGestureRecognizer
        }

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let scroll = gesture.view as? UIScrollView else { return }
            let width = scroll.bounds.width
            guard width > 1 else { return }
            // Position on the visible screen, not in the scrolled strip.
            let location = gesture.location(in: scroll)
            switch ReaderTapZones.action(
                xFraction: (location.x - scroll.contentOffset.x) / width,
                yFraction: (location.y - scroll.contentOffset.y) / max(1, scroll.bounds.height),
                mode: .vertical,
                layout: layout
            ) {
            case .menu:
                onMenu()
            case .next:
                scrollBy(scroll, forward: true)
            case .previous:
                scrollBy(scroll, forward: false)
            }
        }

        private func applyNudgeIfNeeded() {
            guard nudgeToken != appliedNudge, nudgeToken > 0, let scroll = scrollView else { return }
            appliedNudge = nudgeToken
            scrollBy(scroll, forward: nudgeForward)
        }

        private func scrollBy(_ scroll: UIScrollView, forward: Bool) {
            let y = ReaderTapZones.scrolledOffset(
                current: scroll.contentOffset.y,
                viewport: scroll.bounds.height,
                content: scroll.contentSize.height,
                forward: forward,
                advance: advance
            )
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }
}

@MainActor
final class AnchorView: UIView {
    var onMove: ((UIView) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onMove?(self) }
    }
}

private extension UIView {
    /// The scroll view this anchor lives in, or the one beside it when SwiftUI parks a background outside the scroller.
    func enclosingScrollView() -> UIScrollView? {
        var view = superview
        while let current = view {
            if let scroll = current as? UIScrollView { return scroll }
            if let scroll = current.subviews.first(where: { $0 is UIScrollView }) as? UIScrollView {
                return scroll
            }
            view = current.superview
        }
        return nil
    }
}
