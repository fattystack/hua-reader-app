import Foundation

/// What a tap in the reader does. The same three zones are used in every reading mode.
public enum ReaderTapAction: String, Equatable, Sendable {
    case previous
    case menu
    case next

    public var label: String {
        switch self {
        case .previous: "Previous"
        case .menu: "Menu"
        case .next: "Next"
        }
    }
}

/// One vertical band of the Mihon right-and-left layout, in screen fractions (0...1).
public struct ReaderTapZone: Equatable, Sendable {
    public var action: ReaderTapAction
    /// Inclusive start, as a fraction of the width.
    public var minX: Double
    /// Exclusive end, except the last band which runs to the right edge.
    public var maxX: Double

    public init(action: ReaderTapAction, minX: Double, maxX: Double) {
        self.action = action
        self.minX = minX
        self.maxX = maxX
    }

    public var label: String { action.label }
}

/// Tap zones shared by the paged reader and the vertical reader.
///
/// The screen is three vertical bands: a side, the menu, and the other side.
/// Next sits on the side you turn toward. Right-to-left puts it on the left.
/// Left-to-right and vertical put it on the right; vertical then scrolls down
/// for next and up for previous, the same mapping Mihon uses for webtoon.
public enum ReaderTapZones {
    /// Left band is `[0, menuStart)`. A point exactly on the boundary is the menu,
    /// matching the pager's `< width / 3` and `> width * 2 / 3` checks.
    public static let menuStart = 1.0 / 3.0
    public static let menuEnd = 2.0 / 3.0

    /// Webtoon taps advance by three quarters of the viewport, the same step Mihon scrolls.
    public static let verticalAdvanceFraction = 0.75

    public static func action(xFraction: Double, mode: ReadingMode, zoomed: Bool = false) -> ReaderTapAction {
        if zoomed { return .menu }
        let x = min(1, max(0, xFraction.isFinite ? xFraction : 0.5))
        let nextOnLeft = mode == .rtl
        if x < menuStart { return nextOnLeft ? .next : .previous }
        if x > menuEnd { return nextOnLeft ? .previous : .next }
        return .menu
    }

    /// Left, menu, right. The side actions follow `mode`.
    public static func zones(for mode: ReadingMode) -> [ReaderTapZone] {
        [
            ReaderTapZone(action: action(xFraction: 0, mode: mode), minX: 0, maxX: menuStart),
            ReaderTapZone(action: .menu, minX: menuStart, maxX: menuEnd),
            ReaderTapZone(action: action(xFraction: 1, mode: mode), minX: menuEnd, maxX: 1),
        ]
    }

    /// Spoken once with the first-open hint. Names the physical sides, not leading and trailing.
    public static func hintSummary(mode: ReadingMode) -> String {
        zones(for: mode).map { zone in
            let side: String
            if zone.minX == 0 {
                side = "Left"
            } else if zone.maxX == 1 {
                side = "Right"
            } else {
                side = "Center"
            }
            return "\(side), \(zone.label)"
        }.joined(separator: ". ") + "."
    }

    /// Slots to move on screen. Negative is toward the left edge. The menu and vertical
    /// scrolling do not turn a paged slot.
    public static func visualStep(for action: ReaderTapAction, mode: ReadingMode) -> Int? {
        switch (action, mode) {
        case (.menu, _), (_, .vertical):
            nil
        case (.next, .rtl):
            -1
        case (.previous, .rtl):
            1
        case (.next, .ltr):
            1
        case (.previous, .ltr):
            -1
        }
    }

    /// The content offset after a vertical next (`forward`) or previous tap.
    /// Clamped to the scrollable range, so the ends of a chapter stay put.
    public static func scrolledOffset(current: Double, viewport: Double, content: Double, forward: Bool) -> Double {
        let viewport = max(0, viewport)
        let travel = viewport * verticalAdvanceFraction
        let proposed = current + (forward ? travel : -travel)
        let limit = max(0, content - viewport)
        return min(max(0, proposed), limit)
    }
}

/// The first time the reader opens, the zone hint is shown once and then remembered.
public enum ReaderTapHint {
    /// UserDefaults flag. Missing or false means the hint still needs to be shown.
    public static let seenKey = "readerTapZonesSeen"

    public static func shouldShow(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: seenKey) == false
    }

    public static func markSeen(in defaults: UserDefaults) {
        defaults.set(true, forKey: seenKey)
    }
}
