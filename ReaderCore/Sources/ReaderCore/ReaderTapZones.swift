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

/// How the screen splits into tap zones. Picked in Reader settings.
public enum ReaderTapLayout: String, CaseIterable, Sendable {
    /// Mihon's right-and-left bands. The default, and the only layout before the setting existed.
    case sides
    /// Mihon's L: the top band goes back, the bottom band goes forward, the middle row is the side bands.
    case lShape
    /// Every tap opens the menu. Pages turn by swiping.
    case off

    public static let key = "readerTapLayout"

    public var label: String {
        switch self {
        case .sides: "Left and right"
        case .lShape: "L-shape"
        case .off: "Off"
        }
    }
}

/// One rectangle of a tap layout, in screen fractions (0...1).
public struct ReaderTapZone: Equatable, Sendable {
    public var action: ReaderTapAction
    /// Inclusive start, as a fraction of the width.
    public var minX: Double
    /// Exclusive end, except the last band which runs to the right edge.
    public var maxX: Double
    public var minY: Double
    public var maxY: Double

    public init(action: ReaderTapAction, minX: Double, maxX: Double, minY: Double = 0, maxY: Double = 1) {
        self.action = action
        self.minX = minX
        self.maxX = maxX
        self.minY = minY
        self.maxY = maxY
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

    public static func action(
        xFraction: Double,
        yFraction: Double = 0.5,
        mode: ReadingMode,
        layout: ReaderTapLayout = .sides,
        zoomed: Bool = false
    ) -> ReaderTapAction {
        if zoomed || layout == .off { return .menu }
        let x = min(1, max(0, xFraction.isFinite ? xFraction : 0.5))
        let y = min(1, max(0, yFraction.isFinite ? yFraction : 0.5))
        if layout == .lShape, y < menuStart { return .previous }
        if layout == .lShape, y > menuEnd { return .next }
        let nextOnLeft = mode == .rtl
        if x < menuStart { return nextOnLeft ? .next : .previous }
        if x > menuEnd { return nextOnLeft ? .previous : .next }
        return .menu
    }

    /// Left, menu, right. The side actions follow `mode`. L-shape adds full-width top and bottom bands.
    public static func zones(for mode: ReadingMode, layout: ReaderTapLayout = .sides) -> [ReaderTapZone] {
        switch layout {
        case .off:
            return [ReaderTapZone(action: .menu, minX: 0, maxX: 1)]
        case .sides:
            return [
                ReaderTapZone(action: action(xFraction: 0, mode: mode), minX: 0, maxX: menuStart),
                ReaderTapZone(action: .menu, minX: menuStart, maxX: menuEnd),
                ReaderTapZone(action: action(xFraction: 1, mode: mode), minX: menuEnd, maxX: 1),
            ]
        case .lShape:
            return [
                ReaderTapZone(action: .previous, minX: 0, maxX: 1, minY: 0, maxY: menuStart),
                ReaderTapZone(action: action(xFraction: 0, mode: mode), minX: 0, maxX: menuStart, minY: menuStart, maxY: menuEnd),
                ReaderTapZone(action: .menu, minX: menuStart, maxX: menuEnd, minY: menuStart, maxY: menuEnd),
                ReaderTapZone(action: action(xFraction: 1, mode: mode), minX: menuEnd, maxX: 1, minY: menuStart, maxY: menuEnd),
                ReaderTapZone(action: .next, minX: 0, maxX: 1, minY: menuEnd, maxY: 1),
            ]
        }
    }

    /// Spoken once with the first-open hint. Names the physical sides, not leading and trailing.
    public static func hintSummary(mode: ReadingMode, layout: ReaderTapLayout = .sides) -> String {
        zones(for: mode, layout: layout).map { zone in
            let side: String
            if zone.minX == 0, zone.maxX == 1 {
                side = zone.maxY <= menuStart ? "Top" : zone.minY >= menuEnd ? "Bottom" : "Anywhere"
            } else if zone.minX == 0 {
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
        case (.menu, _), (_, .vertical), (_, .verticalPaged):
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
    /// `advance` is the fraction of the viewport one tap moves: the webtoon step, or a whole page in the paged strip.
    public static func scrolledOffset(
        current: Double, viewport: Double, content: Double, forward: Bool, advance: Double = verticalAdvanceFraction
    ) -> Double {
        let viewport = max(0, viewport)
        let travel = viewport * max(0, advance)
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
