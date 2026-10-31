import ReaderCore
import SwiftUI

extension ReaderSessionSettings {
    func display(
        background: String,
        brightness: Double,
        keepAwake: Bool,
        spreads: Bool,
        nightLight: Bool,
        warmth: Double,
        scale: String = ReaderScale.fitScreen.rawValue,
        cropBorders: Bool = false
    ) -> ReaderDisplaySettings {
        resolved(ReaderDisplaySettings(
            background: background,
            brightness: brightness,
            keepAwake: keepAwake,
            spreads: spreads,
            nightLight: nightLight,
            warmth: warmth,
            scale: scale,
            cropBorders: cropBorders
        ))
    }

    /// Where the library reader keeps a series' choices: the series name, or the comic itself when it has none.
    static func libraryScope(series: String?, comicID: UUID) -> String {
        if let series, !series.isEmpty { return "library:" + series }
        return comicID.uuidString
    }
}

extension ReaderDisplaySettings {
    var readerScale: ReaderScale { ReaderScale(rawValue: scale) ?? .fitScreen }
}

/// A control binding for one field of the open comic or series. Nil in the session means the app default (`fallback`).
@MainActor
func readerOverrideBinding<T>(
    _ settings: Binding<ReaderSessionSettings>,
    scope: String?,
    keyPath: WritableKeyPath<ReaderSessionSettings, T?>,
    fallback: T
) -> Binding<T> {
    Binding(
        get: { settings.wrappedValue[keyPath: keyPath] ?? fallback },
        set: { newValue in
            var next = settings.wrappedValue
            next[keyPath: keyPath] = newValue
            next = next.clamped()
            settings.wrappedValue = next
            if let scope {
                next.save(to: .standard, scope: scope)
            }
        }
    )
}

/// A raw-value binding as its enum, for the sheet's pickers. An unknown stored value reads as `fallback`.
@MainActor
func readerEnumBinding<Value: RawRepresentable>(_ raw: Binding<Value.RawValue>, fallback: Value) -> Binding<Value> {
    Binding(
        get: { Value(rawValue: raw.wrappedValue) ?? fallback },
        set: { raw.wrappedValue = $0.rawValue }
    )
}
