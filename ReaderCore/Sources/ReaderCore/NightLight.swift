import Foundation

/// App-wide amber page tint. These keys are the defaults. A comic or series can override them;
/// the page image is given the value that wins.
public enum NightLight: Sendable {
    public static let enabledKey = "readerNightLight"
    public static let warmthKey = "readerNightLightWarmth"
    /// About 40% when the reader has never stored a warmth.
    public static let defaultWarmth = 0.4
    /// Full warmth. Multiply at this opacity turns white paper a clear peach and leaves black ink black.
    /// The default warmth (40%) is a warm cream, so the top of the slider does not need to go higher.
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

    /// Multiply turns white paper amber and leaves black ink black. Soft light leaves both unchanged.
    /// Reduce Transparency asks for a flat wash instead of a blend.
    public static func usesMultiply(reduceTransparency: Bool) -> Bool {
        !reduceTransparency
    }

    /// Multiply of this tint over an opaque page channel, composited by `opacity`.
    /// White (`base` 1) warms toward amber. Black (`base` 0) stays black.
    public static func composited(base: Double, opacity: Double) -> (red: Double, green: Double, blue: Double) {
        let alpha = min(1, max(0, opacity))
        func channel(_ base: Double, _ source: Double) -> Double {
            let multiplied = base * source
            return (1 - alpha) * base + alpha * multiplied
        }
        return (channel(base, red), channel(base, green), channel(base, blue))
    }
}
