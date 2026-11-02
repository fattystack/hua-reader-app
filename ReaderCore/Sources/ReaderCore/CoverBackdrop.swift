import Foundation

/// The blurred cover behind the top of a series page. The cover is drawn small, `sampleWidth` pixels across, blurred here
/// once, and then stretched to the page's width, which costs nothing while the page scrolls.
public enum CoverBackdrop {
    /// Pixels across the cover is drawn at before it is blurred.
    public static let sampleWidth = 64
    /// The tallest the sample gets, for a very long strip of a cover.
    public static let maxSampleHeight = 192
    /// Three passes of a box this far either side come close to a Gaussian with a sigma of 2.4 pixels: about a 15 point
    /// blur on a phone, so the art reads as shapes and colour under the title rather than detail.
    public static let radius = 2
    public static let passes = 3

    /// The sample's height for a cover of `width` by `height`, at `sampleWidth` across.
    public static func sampleHeight(width: Int, height: Int) -> Int {
        guard width > 0, height > 0 else { return sampleWidth }
        return min(max(1, Int((Double(sampleWidth) * Double(height) / Double(width)).rounded())), maxSampleHeight)
    }

    /// `rgba` (4 bytes a pixel, rows `width` long) box-blurred `passes` times, `radius` pixels either side, with the edge
    /// pixels repeated past the edges so the borders do not darken.
    public static func blurred(
        rgba: [UInt8], width: Int, height: Int, radius: Int = CoverBackdrop.radius, passes: Int = CoverBackdrop.passes
    ) -> [UInt8] {
        guard width > 0, height > 0, radius > 0, rgba.count == width * height * 4 else { return rgba }
        var pixels = rgba
        var scratch = rgba
        for _ in 0..<passes {
            boxPass(from: pixels, into: &scratch, count: width, lines: height, step: 4, lineStep: width * 4, radius: radius)
            boxPass(from: scratch, into: &pixels, count: height, lines: width, step: width * 4, lineStep: 4, radius: radius)
        }
        return pixels
    }

    /// One box pass along each of `lines` lines of `count` pixels. `step` is the bytes from one pixel to the next along a
    /// line, `lineStep` from one line to the next.
    private static func boxPass(
        from source: [UInt8], into target: inout [UInt8], count: Int, lines: Int, step: Int, lineStep: Int, radius: Int
    ) {
        let window = radius * 2 + 1
        for line in 0..<lines {
            let start = line * lineStep
            for channel in 0..<4 {
                func value(_ index: Int) -> Int { Int(source[start + min(max(index, 0), count - 1) * step + channel]) }
                var sum = 0
                for index in -radius...radius { sum += value(index) }
                for index in 0..<count {
                    target[start + index * step + channel] = UInt8((sum + window / 2) / window)
                    sum += value(index + radius + 1) - value(index - radius)
                }
            }
        }
    }
}
