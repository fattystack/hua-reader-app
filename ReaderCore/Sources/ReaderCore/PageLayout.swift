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

/// The space a page is drawn into, in screen pixels. Nil on a side means that side is unbounded,
/// as in the vertical strip where the page is as tall as its width makes it.
/// Pages are decoded to the size they are shown at: smaller looks soft, larger is shrunk on screen and shimmers.
public struct DecodeBox: Hashable, Sendable {
    public var width: Double?
    public var height: Double?

    /// About 96 MB as RGBA. Bounds the native-size decodes of very tall strips and the zoom decode.
    public static let maxArea: Double = 24_000_000

    public init(width: Double?, height: Double?) {
        self.width = width
        self.height = height
    }

    /// The old long-side limit: the page fits in a `side` × `side` square.
    public static func square(_ side: Double) -> DecodeBox { DecodeBox(width: side, height: side) }

    /// A paged-reader slot of `width` × `height` points split into `perSlot` pages.
    /// Fit width leaves the height open; original asks for the page's own pixels.
    /// Cropping enlarges what is left of the page, so it decodes a little larger.
    public static func paged(width: Double, height: Double, displayScale: Double, perSlot: Int, scale: ReaderScale, crop: Bool) -> DecodeBox {
        let headroom = crop ? 1.15 : 1
        let cell = width * displayScale / Double(max(1, perSlot)) * headroom
        switch scale {
        case .fitScreen: return DecodeBox(width: cell, height: height * displayScale * headroom)
        case .fitWidth: return DecodeBox(width: cell, height: nil)
        case .original: return DecodeBox(width: nil, height: nil)
        }
    }

    public func scaled(_ factor: Double) -> DecodeBox {
        DecodeBox(width: width.map { $0 * factor }, height: height.map { $0 * factor })
    }

    /// The long side to decode an `image` at: fitted inside the box, never above the image's own size,
    /// and no more than `maxArea` pixels.
    public func longSide(for image: PixelSize, maxArea: Double = DecodeBox.maxArea) -> Int {
        let w = Double(max(1, image.width)), h = Double(max(1, image.height))
        var scale = 1.0
        if let width, width > 0 { scale = min(scale, width / w) }
        if let height, height > 0 { scale = min(scale, height / h) }
        let area = w * h * scale * scale
        if area > maxArea { scale *= (maxArea / area).squareRoot() }
        return max(1, Int((max(w, h) * scale).rounded()))
    }

    /// Stable cache key part.
    public var key: String {
        func side(_ value: Double?) -> String { value.flatMap { $0.isFinite ? String(Int($0.rounded())) : nil } ?? "any" }
        return "\(side(width))x\(side(height))"
    }
}
