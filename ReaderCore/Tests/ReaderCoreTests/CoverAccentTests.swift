import Foundation
import Testing
@testable import ReaderCore

@Suite struct CoverAccentTests {
    private let page = CoverAccent.RGB(hex: 0x222831)
    private let white = CoverAccent.RGB(hex: 0xFFFFFF)
    private let black = CoverAccent.RGB(hex: 0x000000)

    /// A sample-sized cover painted in runs of (colour, share of the pixels), topped up with white.
    private func cover(_ runs: [(UInt32, Double)], alpha: UInt8 = 255) -> [UInt8] {
        let count = CoverAccent.sampleWidth * CoverAccent.sampleHeight
        var pixels: [UInt8] = []
        for (hex, share) in runs {
            let pixel = [UInt8(hex >> 16 & 0xFF), UInt8(hex >> 8 & 0xFF), UInt8(hex & 0xFF), alpha]
            for _ in 0..<Int((Double(count) * share).rounded()) { pixels += pixel }
        }
        while pixels.count < count * 4 { pixels += [255, 255, 255, 255] }
        return Array(pixels.prefix(count * 4))
    }

    /// Distance between two hues on the wheel, 0...0.5.
    private func hueDistance(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b)
        return min(d, 1 - d)
    }

    @Test func contrastMatchesWCAG() {
        #expect(abs(white.luminance - 1) < 0.0001)
        #expect(black.luminance == 0)
        #expect(abs(white.contrast(with: black) - 21) < 0.0001)
    }

    @Test func greyCoverKeepsTheAppAccent() {
        #expect(CoverAccent.from(rgba: cover([(0xFFFFFF, 0.4), (0x777777, 0.3), (0x111111, 0.3)]), darkPage: page) == nil)
    }

    @Test func aSmallMarkOnBlackAndWhiteArtIsIgnored() {
        let pixels = cover([(0xF4F4F2, 0.6), (0x1A1A1A, 0.37), (0xD0202A, 0.03)])
        #expect(CoverAccent.from(rgba: pixels, darkPage: page) == nil)
    }

    @Test func aColouredTitleOnBlackAndWhiteArtSetsTheAccent() throws {
        let pixels = cover([(0xF4F4F2, 0.55), (0x1A1A1A, 0.39), (0xD0202A, 0.06)])
        let base = try #require(CoverAccent.prominent(rgba: pixels))
        #expect(hueDistance(base.hue, CoverAccent.RGB(hex: 0xD0202A).hue) < 0.02)
    }

    @Test func vividColourBeatsALargerAreaOfSkinTone() throws {
        let pixels = cover([(0xFBF7F2, 0.25), (0xF1C6A8, 0.40), (0x1F4FD8, 0.35)])
        let base = try #require(CoverAccent.prominent(rgba: pixels))
        #expect(hueDistance(base.hue, CoverAccent.RGB(hex: 0x1F4FD8).hue) < 0.02)
    }

    @Test func pureColourOutweighsItsBlendedEdges() throws {
        // A hot pink title on a dark page: shrinking the cover blends the title's edges into a dull magenta.
        let pixels = cover([(0x191C33, 0.80), (0xFF5FA2, 0.08), (0xA34476, 0.12)])
        let base = try #require(CoverAccent.prominent(rgba: pixels))
        #expect(base.red > 0.85)
    }

    @Test(arguments: [UInt32(0xFF0000), 0x1A237E, 0xF2C230, 0xA7DCC8, 0xFF5FA2, 0x00FF00, 0x0000FF])
    func accentReadsOnBothPagesAndKeepsItsHue(hex: UInt32) throws {
        let accent = try #require(CoverAccent.from(rgba: cover([(hex, 1)]), darkPage: page))
        let hue = CoverAccent.RGB(hex: hex).hue
        // Dark: text on the accent is the page colour.
        #expect(accent.dark.contrast(with: page) >= 4.5)
        #expect(accent.dark.luminance <= CoverAccent.darkMaximumLuminance + 0.001)
        // Light: on a white page, under black text.
        #expect(accent.light.contrast(with: white) >= 4.5)
        #expect(accent.light.contrast(with: black) >= 4.5)
        #expect(hueDistance(accent.dark.hue, hue) < 0.01)
        #expect(hueDistance(accent.light.hue, hue) < 0.01)
    }

    @Test func transparentPixelsAreSkipped() {
        let count = CoverAccent.sampleWidth * CoverAccent.sampleHeight
        let clear = [UInt8](repeating: 0, count: count / 2 * 4)
        let green = Array(cover([(0x22AA44, 1)]).prefix(count / 2 * 4))
        let grey = [UInt8](repeating: 119, count: count / 2 * 4).enumerated().map { $0.offset % 4 == 3 ? 255 : $0.element }
        #expect(CoverAccent.from(rgba: green + clear, darkPage: page) != nil)
        #expect(CoverAccent.from(rgba: grey + clear, darkPage: page) == nil)
    }
}
