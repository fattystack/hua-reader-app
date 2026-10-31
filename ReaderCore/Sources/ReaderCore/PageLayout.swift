import Foundation

/// How a page is sized in paged reading. The strip always fits the width.
public enum ReaderScale: String, CaseIterable, Sendable {
    case fitScreen
    /// The page fills the width and a page taller than the screen scrolls inside its slot.
    case fitWidth
    /// One page pixel per screen pixel, never enlarged. A page wider than the screen fits the width instead.
    case original

    public static let key = "readerScale"

    public var label: String {
        switch self {
        case .fitScreen: "Fit screen"
        case .fitWidth: "Fit width"
        case .original: "Original"
        }
    }

    /// The reader sheet's segmented control: Screen | Width | Original.
    public var shortLabel: String {
        switch self {
        case .fitScreen: "Screen"
        case .fitWidth: "Width"
        case .original: "Original"
        }
    }
}

/// Defaults for page layout that have no per-series override.
public enum PageLayoutSettings {
    /// Empty space on each side of the page, as a percent of the screen width.
    public static let sidePaddingKey = "readerSidePadding"
    public static let sidePaddingOptions = [0, 5, 10, 15]
    /// Trim plain margins around scanned pages. Paged reading only.
    public static let cropBordersKey = "readerCropBorders"
}

/// Finds the plain margins around a scanned page, so the reader can trim them before showing it.
public enum PageBorders {
    public struct Insets: Equatable, Sendable {
        public var top: Int
        public var left: Int
        public var bottom: Int
        public var right: Int

        public init(top: Int, left: Int, bottom: Int, right: Int) {
            self.top = top
            self.left = left
            self.bottom = bottom
            self.right = right
        }
    }

    /// Rows and columns to cut from each edge of a `width` × `height` 8-bit luminance buffer, top row first.
    /// A line is border when at most 1% of it differs from the top-left pixel by more than `tolerance`.
    /// Nil when there is nothing to cut, or when the cut would take more than half the page (a blank or flat page).
    /// shortcut: one reference colour from the top-left corner; a page with a stray mark there is left uncropped.
    public static func insets(luminance: [UInt8], width: Int, height: Int, tolerance: Int = 24) -> Insets? {
        guard width > 2, height > 2, luminance.count >= width * height else { return nil }
        let reference = Int(luminance[0])
        func plain(_ count: Int, _ value: (Int) -> UInt8) -> Bool {
            var off = 0
            for index in 0..<count where abs(Int(value(index)) - reference) > tolerance {
                off += 1
                if off * 100 > count { return false }
            }
            return true
        }
        func row(_ y: Int) -> Bool { plain(width) { luminance[y * width + $0] } }
        func column(_ x: Int) -> Bool { plain(height) { luminance[$0 * width + x] } }

        var top = 0
        while top < height, row(top) { top += 1 }
        var bottom = 0
        while bottom < height - top, row(height - 1 - bottom) { bottom += 1 }
        var left = 0
        while left < width, column(left) { left += 1 }
        var right = 0
        while right < width - left, column(width - 1 - right) { right += 1 }

        guard (top + bottom) * 2 <= height, (left + right) * 2 <= width else { return nil }
        let insets = Insets(top: top, left: left, bottom: bottom, right: right)
        return insets == Insets(top: 0, left: 0, bottom: 0, right: 0) ? nil : insets
    }
}
