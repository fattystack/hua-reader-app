import Foundation
import Testing
@testable import ReaderCore

@Suite struct NightLightTests {
    @Test func defaultsAreOffAtFortyPercent() {
        #expect(NightLight.defaultWarmth == 0.4)
        #expect(NightLight.opacity(enabled: false, warmth: 1) == 0)
        #expect(NightLight.opacity(enabled: true, warmth: NightLight.defaultWarmth) == NightLight.defaultWarmth * NightLight.maxOpacity)
        #expect(NightLight.opacity(enabled: true, warmth: 1) == NightLight.maxOpacity)
    }

    @Test func warmthClampsAndScalesOpacity() {
        #expect(NightLight.clampedWarmth(-1) == 0)
        #expect(NightLight.clampedWarmth(2) == 1)
        #expect(NightLight.opacity(enabled: true, warmth: -1) == 0)
        #expect(NightLight.opacity(enabled: true, warmth: 2) == NightLight.maxOpacity)
    }

    @Test func tintIsAmber() {
        #expect(abs(NightLight.red - 1) < 0.0001)
        #expect(abs(NightLight.green - (154.0 / 255.0)) < 0.0001)
        #expect(abs(NightLight.blue - (60.0 / 255.0)) < 0.0001)
    }

    @Test func reduceTransparencyDropsTheBlend() {
        #expect(NightLight.usesMultiply(reduceTransparency: false))
        #expect(!NightLight.usesMultiply(reduceTransparency: true))
    }

    @Test func multiplyWarmsWhitePaperAndKeepsInkBlack() {
        let paper = NightLight.composited(base: 1, opacity: NightLight.opacity(enabled: true, warmth: NightLight.defaultWarmth))
        // Warmth 40% must read as warm paper, not untouched white. Red stays 1; blue drops.
        #expect(abs(paper.red - 1) < 0.0001)
        #expect(paper.blue < 0.90)
        #expect(paper.blue < paper.green)
        #expect(paper.green < paper.red)
        let full = NightLight.composited(base: 1, opacity: NightLight.opacity(enabled: true, warmth: 1))
        // Full warmth stays a light peach, not a solid #FF9A3C.
        #expect(full.blue > 0.55)
        let ink = NightLight.composited(base: 0, opacity: NightLight.opacity(enabled: true, warmth: 1))
        #expect(ink.red == 0)
        #expect(ink.green == 0)
        #expect(ink.blue == 0)
    }
}
