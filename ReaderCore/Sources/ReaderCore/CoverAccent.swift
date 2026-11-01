import Foundation

/// The accent a series page takes from its cover: the cover's most prominent vivid colour, moved in lightness until a
/// button in it reads on the page. Covers with too little colour (black-and-white art, greys) give nil and keep the app's
/// accent.
public struct CoverAccent: Equatable, Sendable {
    /// sRGB, each channel 0...1.
    public struct RGB: Equatable, Sendable {
        public var red: Double
        public var green: Double
        public var blue: Double

        public init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        public init(hex: UInt32) {
            self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
        }

        /// WCAG relative luminance.
        public var luminance: Double {
            func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        /// WCAG contrast ratio, 1...21.
        public func contrast(with other: RGB) -> Double {
            let (a, b) = (luminance, other.luminance)
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }

        /// Hue 0..<1, as on a colour wheel starting at red.
        public var hue: Double {
            let high = max(red, green, blue), chroma = high - min(red, green, blue)
            guard chroma > 0 else { return 0 }
            let sixths: Double
            if high == red {
                sixths = (green - blue) / chroma
            } else if high == green {
                sixths = (blue - red) / chroma + 2
            } else {
                sixths = (red - green) / chroma + 4
            }
            let turn = sixths / 6
            return turn < 0 ? turn + 1 : turn
        }

        /// HSL saturation.
        var hslSaturation: Double {
            let high = max(red, green, blue), low = min(red, green, blue)
            guard high > low else { return 0 }
            let lightness = (high + low) / 2
            return lightness <= 0.5 ? (high - low) / (high + low) : (high - low) / (2 - high - low)
        }

        /// The same hue at `luminance`, with HSL saturation raised to at least `saturation`. Only lightness moves after
        /// that, and luminance rises with lightness, so a binary search finds it.
        func withLuminance(_ target: Double, saturation: Double) -> RGB {
            let hue = self.hue, saturated = max(hslSaturation, saturation)
            var low = 0.0, high = 1.0
            for _ in 0..<40 {
                let mid = (low + high) / 2
                if RGB.hsl(hue, saturated, mid).luminance < target { low = mid } else { high = mid }
            }
            return RGB.hsl(hue, saturated, (low + high) / 2)
        }

        static func hsl(_ hue: Double, _ saturation: Double, _ lightness: Double) -> RGB {
            guard saturation > 0 else { return RGB(red: lightness, green: lightness, blue: lightness) }
            let q = lightness < 0.5 ? lightness * (1 + saturation) : lightness + saturation - lightness * saturation
            let p = 2 * lightness - q
            func channel(_ offset: Double) -> Double {
                var t = hue + offset
                if t < 0 { t += 1 }
                if t > 1 { t -= 1 }
                if t < 1.0 / 6 { return p + (q - p) * 6 * t }
                if t < 1.0 / 2 { return q }
                if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
                return p
            }
            return RGB(red: channel(1.0 / 3), green: channel(0), blue: channel(-1.0 / 3))
        }
    }

    /// For the dark page, with text on it in the page colour.
    public var dark: RGB
    /// For a white page, with black text on it.
    public var light: RGB

    /// The size the caller draws the cover at before passing its pixels. Small enough to be instant, big enough that a
    /// thin title still has pixels of its own colour rather than only blends with the art around it.
    public static let sampleWidth = 32
    public static let sampleHeight = 48

    /// Below this share of vivid pixels the cover counts as black and white: one small coloured mark does not set the page.
    static let minimumVividShare = 0.04
    /// Pixels greyer or darker than this are not candidates: paper, ink, shadows.
    static let minimumSaturation = 0.20
    static let minimumValue = 0.25
    static let hueBins = 24
    /// Text on the dark accent is the page colour, so the accent needs 4.5:1 against the page; 4.6 leaves a margin.
    static let darkContrast = 4.6
    /// Brighter than this the accent reads as white, not as a colour.
    static let darkMaximumLuminance = 0.62
    /// Light mode: 4.5:1 against a white page and under black text at once. The window is narrow, so it is one value.
    static let lightLuminance = 0.179
    /// Averaging pixels and lifting dark ones dulls the colour; this keeps it reading as a colour.
    static let minimumHSLSaturation = 0.60

    /// The accent for a cover drawn at `sampleWidth` by `sampleHeight`, or nil when it has too little colour.
    /// - Parameters:
    ///   - rgba: 8 bits a channel, row after row, alpha premultiplied as CoreGraphics draws it.
    ///   - darkPage: the page the dark variant sits on. Its text is the same colour.
    public static func from(rgba: [UInt8], darkPage: RGB) -> CoverAccent? {
        guard let base = prominent(rgba: rgba) else { return nil }
        let minimum = darkContrast * (darkPage.luminance + 0.05) - 0.05
        return CoverAccent(
            dark: base.withLuminance(min(max(base.luminance, minimum), darkMaximumLuminance), saturation: minimumHSLSaturation),
            light: base.withLuminance(lightLuminance, saturation: minimumHSLSaturation)
        )
    }

    /// The cover's most prominent vivid colour. Pixels are binned by hue and weighted by chroma squared, so pure colour
    /// counts for more than the blends at its edges; the strongest run of three neighbouring bins wins and its pixels
    /// are averaged.
    static func prominent(rgba: [UInt8]) -> RGB? {
        var weight = [Double](repeating: 0, count: hueBins)
        var sums = [(red: Double, green: Double, blue: Double)](repeating: (0, 0, 0), count: hueBins)
        var opaque = 0, vivid = 0
        var index = 0
        while index + 3 < rgba.count {
            let alpha = Double(rgba[index + 3])
            defer { index += 4 }
            guard alpha >= 128 else { continue }
            opaque += 1
            let colour = RGB(
                red: min(1, Double(rgba[index]) / alpha), green: min(1, Double(rgba[index + 1]) / alpha), blue: min(1, Double(rgba[index + 2]) / alpha)
            )
            let high = max(colour.red, colour.green, colour.blue)
            let chroma = high - min(colour.red, colour.green, colour.blue)
            guard high >= minimumValue, high > 0, chroma / high >= minimumSaturation else { continue }
            vivid += 1
            let w = chroma * chroma
            let bin = min(hueBins - 1, Int(colour.hue * Double(hueBins)))
            weight[bin] += w
            sums[bin].red += colour.red * w
            sums[bin].green += colour.green * w
            sums[bin].blue += colour.blue * w
        }
        guard opaque > 0, Double(vivid) / Double(opaque) >= minimumVividShare else { return nil }
        func neighbours(_ bin: Int) -> [Int] { [(bin + hueBins - 1) % hueBins, bin, (bin + 1) % hueBins] }
        func strength(_ bin: Int) -> Double { neighbours(bin).reduce(0.0) { $0 + weight[$1] } }
        var best = 0
        for bin in 1..<hueBins where strength(bin) > strength(best) { best = bin }
        let total = strength(best)
        guard total > 0 else { return nil }
        var red = 0.0, green = 0.0, blue = 0.0
        for bin in neighbours(best) {
            red += sums[bin].red
            green += sums[bin].green
            blue += sums[bin].blue
        }
        return RGB(red: red / total, green: green / total, blue: blue / total)
    }
}
