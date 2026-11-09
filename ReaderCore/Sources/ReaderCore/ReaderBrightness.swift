import Foundation
import Observation

/// The readers' brightness, app-wide. The Reading sheet's slider changes `value` many times a second; held here instead
/// of in `@AppStorage`, a change redraws only the view that reads it (the app's dimming layer) rather than the whole
/// reader, and it reaches the defaults once the slider rests instead of on every step of a drag.
/// One instance for every reader, so a reader opened (or swapped in for the next chapter) before the save gets the
/// value just set.
@MainActor
@Observable
public final class ReaderBrightness {
    public static let shared = ReaderBrightness()

    /// Within `ReaderDisplaySettings.clampedBrightness`'s range when read from the defaults; the slider keeps it there.
    public var value: Double {
        didSet {
            guard !reloading else { return }
            dirty = true
            scheduleSave()
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let delay: Duration
    @ObservationIgnored private var reloading = false
    /// The value was set since it was last read or saved. Only then does `save` write, so a reader closing never
    /// puts back a value that something else (More → Reader in another window, a restore) has since replaced.
    @ObservationIgnored private var dirty = false
    /// The write waiting for the slider to rest. Visible to tests so they can await it.
    @ObservationIgnored private(set) var pendingSave: Task<Void, Never>?

    /// `delay` is how long the value must rest before it is written.
    public init(defaults: UserDefaults = .standard, delay: Duration = .milliseconds(400)) {
        self.defaults = defaults
        self.delay = delay
        value = Self.stored(in: defaults)
    }

    private static func stored(in defaults: UserDefaults) -> Double {
        ReaderDisplaySettings.clampedBrightness((defaults.object(forKey: ReaderDisplaySettings.brightnessKey) as? Double) ?? 1)
    }

    /// Picks up a change made elsewhere (More → Reader) since the value was read. A value not yet saved is newer, and
    /// stays.
    public func reload() {
        guard !dirty else { return }
        let stored = Self.stored(in: defaults)
        guard stored != value else { return }
        reloading = true
        value = stored
        reloading = false
    }

    /// Writes a changed value now. Called when a reader closes or the app leaves the foreground.
    public func save() {
        pendingSave?.cancel()
        pendingSave = nil
        guard dirty else { return }
        dirty = false
        defaults.set(value, forKey: ReaderDisplaySettings.brightnessKey)
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }
}
