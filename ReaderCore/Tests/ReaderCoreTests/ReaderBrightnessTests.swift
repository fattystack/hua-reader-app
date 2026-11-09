import Foundation
import Testing
@testable import ReaderCore

@MainActor
@Suite struct ReaderBrightnessTests {
    private let key = ReaderDisplaySettings.brightnessKey

    private func defaults() -> (UserDefaults, String) {
        let name = "ReaderBrightnessTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    @Test func startsFromTheStoredValueClamped() {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        #expect(ReaderBrightness(defaults: store).value == 1)
        store.set(0.05, forKey: key)
        #expect(ReaderBrightness(defaults: store).value == 0.2)
    }

    @Test func aChangeIsWrittenOnlyOnceItRests() async {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        let brightness = ReaderBrightness(defaults: store, delay: .milliseconds(10))
        brightness.value = 0.7
        brightness.value = 0.5
        // The write waits for the main actor, which this test holds until it awaits.
        #expect(store.object(forKey: key) == nil)
        await brightness.pendingSave?.value
        #expect(store.double(forKey: key) == 0.5)
        #expect(brightness.pendingSave == nil)
    }

    @Test func saveWritesAtOnceAndDropsThePendingWrite() async {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        let brightness = ReaderBrightness(defaults: store, delay: .seconds(60))
        brightness.value = 0.4
        let pending = brightness.pendingSave
        brightness.save()
        #expect(store.double(forKey: key) == 0.4)
        #expect(brightness.pendingSave == nil)
        await pending?.value
        #expect(pending?.isCancelled == true)
    }

    @Test func saveWithoutAChangeWritesNothing() {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        store.set(0.6, forKey: key)
        let brightness = ReaderBrightness(defaults: store)
        // Changed elsewhere (More → Reader in another window) while this instance still holds 0.6.
        store.set(0.3, forKey: key)
        brightness.save()
        #expect(store.double(forKey: key) == 0.3)
    }

    @Test func reloadTakesANewerStoredValue() {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        let brightness = ReaderBrightness(defaults: store, delay: .seconds(60))
        store.set(0.35, forKey: key)
        brightness.reload()
        #expect(brightness.value == 0.35)
        // Taking the stored value is not a change: nothing is pending and nothing is written back.
        #expect(brightness.pendingSave == nil)
    }

    @Test func reloadKeepsAValueNotYetSaved() {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        let brightness = ReaderBrightness(defaults: store, delay: .seconds(60))
        brightness.value = 0.5
        store.set(0.9, forKey: key)
        brightness.reload()
        #expect(brightness.value == 0.5)
        brightness.save()
        #expect(store.double(forKey: key) == 0.5)
    }
}
