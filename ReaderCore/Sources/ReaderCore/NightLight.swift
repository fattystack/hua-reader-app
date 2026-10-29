import Foundation

/// App-wide amber page tint. Keys match the reader sheet's `@AppStorage` so a value written
/// here is the one the overlay reads.
public enum NightLight: Sendable {
    public static let enabledKey = "readerNightLight"
    public static let warmthKey = "readerNightLightWarmth"
    /// About 40% when the reader has never stored a warmth.
    public static let defaultWarmth = 0.4
    /// Full warmth. The wash stays translucent so line art still reads.
    public static let maxOpacity = 0.45
    /// #FF9A3C
    public static let red = 1.0
    public static let green = 154.0 / 255.0
    public static let blue = 60.0 / 255.0

    public static func clampedWarmth(_ warmth: Double) -> Double {
        min(1, max(0, warmth))
    }

    /// Zero while night light is off. Otherwise warmth scaled up to `maxOpacity`.
    public static func opacity(enabled: Bool, warmth: Double) -> Double {
        guard enabled else { return 0 }
        return clampedWarmth(warmth) * maxOpacity
    }

    /// Soft light still colors a black page. Multiply would leave the default background unchanged.
    /// Reduce Transparency asks for a flat wash instead of a blend.
    public static func usesSoftLight(reduceTransparency: Bool) -> Bool {
        !reduceTransparency
    }
}

public struct NightLightSettings: Equatable, Sendable {
    public var enabled: Bool
    public var warmth: Double

    public init(enabled: Bool, warmth: Double) {
        self.enabled = enabled
        self.warmth = warmth
    }

    public static let `default` = NightLightSettings(enabled: false, warmth: NightLight.defaultWarmth)

    public func save(to defaults: UserDefaults) {
        defaults.set(enabled, forKey: NightLight.enabledKey)
        defaults.set(NightLight.clampedWarmth(warmth), forKey: NightLight.warmthKey)
    }

    public static func load(from defaults: UserDefaults) -> NightLightSettings {
        let enabled = (defaults.object(forKey: NightLight.enabledKey) as? Bool) ?? false
        let warmth = (defaults.object(forKey: NightLight.warmthKey) as? Double) ?? NightLight.defaultWarmth
        return NightLightSettings(enabled: enabled, warmth: NightLight.clampedWarmth(warmth))
    }
}
