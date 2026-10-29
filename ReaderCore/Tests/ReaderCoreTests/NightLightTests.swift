import Foundation
import Testing
@testable import ReaderCore

@Suite struct NightLightTests {
    @Test func defaultsAreOffAtFortyPercent() {
        let settings = NightLightSettings.default
        #expect(settings.enabled == false)
        #expect(settings.warmth == 0.4)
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
        #expect(NightLight.usesSoftLight(reduceTransparency: false))
        #expect(!NightLight.usesSoftLight(reduceTransparency: true))
    }

    @Test func settingsRoundTrip() {
        let name = "NightLightTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(NightLightSettings.load(from: defaults) == .default)
        NightLightSettings(enabled: true, warmth: 1.5).save(to: defaults)
        #expect(NightLightSettings.load(from: defaults) == NightLightSettings(enabled: true, warmth: 1))
        NightLightSettings(enabled: false, warmth: 0.2).save(to: defaults)
        #expect(NightLightSettings.load(from: defaults) == NightLightSettings(enabled: false, warmth: 0.2))
    }
}
