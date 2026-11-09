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

/// The readers' brightness, app-wide. The slider changes `value` many times a second; held here instead of in
/// `@AppStorage`, a change redraws only `ReaderDimming` rather than the whole reader (its pages or web view, its chrome
/// and the open sheet), and it reaches the defaults once the slider rests instead of on every step of a drag.
/// One instance for every reader, so a reader opened (or swapped in for the next chapter) before the save gets the
/// value just set.
@MainActor
@Observable
final class ReaderBrightness {
    static let shared = ReaderBrightness()

    var value: Double {
        didSet { if !reloading { scheduleSave() } }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var reloading = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        value = Self.stored(in: defaults)
    }

    private static func stored(in defaults: UserDefaults) -> Double {
        ReaderDisplaySettings.clampedBrightness((defaults.object(forKey: ReaderDisplaySettings.brightnessKey) as? Double) ?? 1)
    }

    /// For the Reading sheet's slider. Building it reads nothing, so the reader that hands it over does not redraw
    /// when the value changes.
    var binding: Binding<Double> {
        Binding(get: { self.value }, set: { self.value = $0 })
    }

    /// Picks up a change made in More → Reader while no reader was open. A value still waiting to be saved is newer.
    func reload() {
        guard saveTask == nil else { return }
        let stored = Self.stored(in: defaults)
        guard stored != value else { return }
        reloading = true
        value = stored
        reloading = false
    }

    /// Writes the value now. Called when a reader closes or the app leaves the foreground.
    func save() {
        saveTask?.cancel()
        saveTask = nil
        if defaults.object(forKey: ReaderDisplaySettings.brightnessKey) as? Double != value {
            defaults.set(value, forKey: ReaderDisplaySettings.brightnessKey)
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }
}

/// The black layer over the page that dims it below the screen's own brightness. Its own view, so it is the only thing
/// that redraws as the slider moves.
struct ReaderDimming: View {
    let brightness: ReaderBrightness

    var body: some View {
        Color.black.opacity(1 - ReaderDisplaySettings.clampedBrightness(brightness.value))
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
