import Foundation

/// App-wide reader defaults. The keys match what the reader already stored, so a value set
/// before per-series overrides existed stays the default.
public struct ReaderDisplaySettings: Equatable, Sendable {
    public static let backgroundKey = "readerBackground"
    public static let brightnessKey = "readerBrightness"
    public static let keepAwakeKey = "readerKeepAwake"
    public static let spreadsKey = "readerSpreads"
    public static let fallbackBackground = "black"

    public var background: String
    public var brightness: Double
    public var keepAwake: Bool
    public var spreads: Bool
    public var nightLight: Bool
    public var warmth: Double
    /// A `ReaderScale` raw value. Paged reading only.
    public var scale: String
    /// Trim plain margins. Paged reading only.
    public var cropBorders: Bool

    public init(
        background: String,
        brightness: Double,
        keepAwake: Bool,
        spreads: Bool,
        nightLight: Bool,
        warmth: Double,
        scale: String = ReaderScale.fitScreen.rawValue,
        cropBorders: Bool = false
    ) {
        self.background = background
        self.brightness = Self.clampedBrightness(brightness)
        self.keepAwake = keepAwake
        self.spreads = spreads
        self.nightLight = nightLight
        self.warmth = NightLight.clampedWarmth(warmth)
        self.scale = scale
        self.cropBorders = cropBorders
    }

    public static let `default` = ReaderDisplaySettings(
        background: fallbackBackground,
        brightness: 1,
        keepAwake: true,
        spreads: true,
        nightLight: false,
        warmth: NightLight.defaultWarmth
    )

    /// The brightness slider's range.
    public static func clampedBrightness(_ value: Double) -> Double {
        min(1, max(0.2, value))
    }

    public static func load(from defaults: UserDefaults) -> ReaderDisplaySettings {
        let brightness = (defaults.object(forKey: brightnessKey) as? Double) ?? 1
        let warmth = (defaults.object(forKey: NightLight.warmthKey) as? Double) ?? NightLight.defaultWarmth
        return ReaderDisplaySettings(
            background: defaults.string(forKey: backgroundKey) ?? fallbackBackground,
            brightness: brightness,
            keepAwake: (defaults.object(forKey: keepAwakeKey) as? Bool) ?? true,
            spreads: (defaults.object(forKey: spreadsKey) as? Bool) ?? true,
            nightLight: (defaults.object(forKey: NightLight.enabledKey) as? Bool) ?? false,
            warmth: warmth,
            scale: defaults.string(forKey: ReaderScale.key) ?? ReaderScale.fitScreen.rawValue,
            cropBorders: (defaults.object(forKey: PageLayoutSettings.cropBordersKey) as? Bool) ?? false
        )
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(background, forKey: Self.backgroundKey)
        defaults.set(brightness, forKey: Self.brightnessKey)
        defaults.set(keepAwake, forKey: Self.keepAwakeKey)
        defaults.set(spreads, forKey: Self.spreadsKey)
        defaults.set(nightLight, forKey: NightLight.enabledKey)
        defaults.set(NightLight.clampedWarmth(warmth), forKey: NightLight.warmthKey)
        defaults.set(scale, forKey: ReaderScale.key)
        defaults.set(cropBorders, forKey: PageLayoutSettings.cropBordersKey)
    }
}

/// Display choices for one comic or series. A nil field uses the app default.
/// Reading mode stays where it already lives (the comic, or `readingMode:` plus the series key).
/// Scale, background and crop borders are the per-series choices of the reader sheet. Brightness is global
/// since the v4 sheet; a stored value is kept for older builds but the reader no longer applies it.
public struct ReaderSessionSettings: Equatable, Sendable, Codable {
    public static let keyPrefix = "readerSession:"

    public var background: String?
    public var brightness: Double?
    public var keepAwake: Bool?
    public var spreads: Bool?
    public var nightLight: Bool?
    public var warmth: Double?
    /// A `ReaderScale` raw value.
    public var scale: String?
    public var cropBorders: Bool?

    public init(
        background: String? = nil,
        brightness: Double? = nil,
        keepAwake: Bool? = nil,
        spreads: Bool? = nil,
        nightLight: Bool? = nil,
        warmth: Double? = nil,
        scale: String? = nil,
        cropBorders: Bool? = nil
    ) {
        self.background = background
        self.brightness = brightness
        self.keepAwake = keepAwake
        self.spreads = spreads
        self.nightLight = nightLight
        self.warmth = warmth
        self.scale = scale
        self.cropBorders = cropBorders
    }

    public static func storageKey(scope: String) -> String { keyPrefix + scope }

    public func resolved(_ defaults: ReaderDisplaySettings) -> ReaderDisplaySettings {
        let clamped = self.clamped()
        return ReaderDisplaySettings(
            background: clamped.background ?? defaults.background,
            brightness: clamped.brightness ?? defaults.brightness,
            keepAwake: clamped.keepAwake ?? defaults.keepAwake,
            spreads: clamped.spreads ?? defaults.spreads,
            nightLight: clamped.nightLight ?? defaults.nightLight,
            warmth: clamped.warmth ?? defaults.warmth,
            scale: clamped.scale ?? defaults.scale,
            cropBorders: clamped.cropBorders ?? defaults.cropBorders
        )
    }

    /// Only what the v4 sheet edits for a series: background, scale and crop borders. Brightness is global,
    /// and the other fields have no control, so a value an older build stored must not come back.
    public var sheetChoices: ReaderSessionSettings {
        ReaderSessionSettings(background: background, scale: scale, cropBorders: cropBorders)
    }

    public func clamped() -> ReaderSessionSettings {
        ReaderSessionSettings(
            background: background,
            brightness: brightness.map(ReaderDisplaySettings.clampedBrightness),
            keepAwake: keepAwake,
            spreads: spreads,
            nightLight: nightLight,
            warmth: warmth.map(NightLight.clampedWarmth),
            scale: scale.flatMap { ReaderScale(rawValue: $0)?.rawValue },
            cropBorders: cropBorders
        )
    }

    public static func load(from defaults: UserDefaults, scope: String) -> ReaderSessionSettings {
        guard let data = defaults.data(forKey: storageKey(scope: scope)),
              let stored = try? JSONDecoder().decode(ReaderSessionSettings.self, from: data) else {
            return ReaderSessionSettings()
        }
        return stored.clamped()
    }

    /// Removes the key when nothing is overridden, so the scope follows the defaults again.
    public func save(to defaults: UserDefaults, scope: String) {
        let stored = clamped()
        let key = Self.storageKey(scope: scope)
        guard stored != ReaderSessionSettings() else {
            defaults.removeObject(forKey: key)
            return
        }
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: key)
        }
    }
}
