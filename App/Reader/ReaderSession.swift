import ReaderCore
import SwiftUI

extension ReaderSessionSettings {
    func display(
        background: String,
        brightness: Double,
        keepAwake: Bool,
        spreads: Bool,
        nightLight: Bool,
        warmth: Double
    ) -> ReaderDisplaySettings {
        resolved(ReaderDisplaySettings(
            background: background,
            brightness: brightness,
            keepAwake: keepAwake,
            spreads: spreads,
            nightLight: nightLight,
            warmth: warmth
        ))
    }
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
