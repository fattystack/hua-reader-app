import Foundation
import Testing
@testable import ReaderCore

@Suite struct ReaderDisplayTests {
    private func defaults() -> (UserDefaults, String) {
        let name = "ReaderDisplayTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    @Test func missingValuesAreTheDefaults() {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        #expect(ReaderDisplaySettings.load(from: store) == .default)
        #expect(ReaderSessionSettings.load(from: store, scope: "comic").resolved(.default) == .default)
    }

    @Test func oneOverrideLeavesTheOtherFieldsOnTheDefault() {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        ReaderSessionSettings(brightness: 0.5).save(to: store, scope: "series-a")
        let loaded = ReaderSessionSettings.load(from: store, scope: "series-a")
        #expect(loaded.brightness == 0.5)
        #expect(loaded.background == nil)
        #expect(loaded.nightLight == nil)
        let resolved = loaded.resolved(.default)
        #expect(resolved.brightness == 0.5)
        #expect(resolved.background == ReaderDisplaySettings.fallbackBackground)
        #expect(resolved.nightLight == false)
        #expect(resolved.keepAwake == true)
    }

    @Test func changingTheDefaultDoesNotClobberAnOverride() {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        ReaderSessionSettings(nightLight: true).save(to: store, scope: "comic")
        var app = ReaderDisplaySettings.default
        app.nightLight = false
        app.background = "white"
        app.warmth = 1
        app.save(to: store)
        let resolved = ReaderSessionSettings.load(from: store, scope: "comic").resolved(ReaderDisplaySettings.load(from: store))
        #expect(resolved.nightLight == true)
        #expect(resolved.background == "white")
        #expect(resolved.warmth == 1)
        #expect((store.object(forKey: NightLight.enabledKey) as? Bool) == false)
        #expect((store.object(forKey: NightLight.warmthKey) as? Double) == 1)
    }

    @Test func scopesStaySeparate() {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        ReaderSessionSettings(background: "white").save(to: store, scope: "one")
        ReaderSessionSettings(spreads: false).save(to: store, scope: "two")
        #expect(ReaderSessionSettings.load(from: store, scope: "one").background == "white")
        #expect(ReaderSessionSettings.load(from: store, scope: "one").spreads == nil)
        #expect(ReaderSessionSettings.load(from: store, scope: "two").spreads == false)
        #expect(ReaderSessionSettings.load(from: store, scope: "two").background == nil)
    }

    @Test func emptySessionRemovesTheStoredOverride() {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        let key = ReaderSessionSettings.storageKey(scope: "comic")
        ReaderSessionSettings(keepAwake: false).save(to: store, scope: "comic")
        #expect(store.data(forKey: key) != nil)
        ReaderSessionSettings().save(to: store, scope: "comic")
        #expect(store.object(forKey: key) == nil)
    }

    @Test func outOfRangeValuesClamp() {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        ReaderSessionSettings(brightness: -1, warmth: 4).save(to: store, scope: "comic")
        let loaded = ReaderSessionSettings.load(from: store, scope: "comic")
        #expect(loaded.brightness == 0.2)
        #expect(loaded.warmth == 1)
        let resolved = ReaderSessionSettings(brightness: 8, warmth: -3).resolved(.default)
        #expect(resolved.brightness == 1)
        #expect(resolved.warmth == 0)
    }

    @Test func scaleAndCropFollowTheSeriesThenTheDefaults() {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        store.set(ReaderScale.fitWidth.rawValue, forKey: ReaderScale.key)
        store.set(true, forKey: PageLayoutSettings.cropBordersKey)
        let app = ReaderDisplaySettings.load(from: store)
        #expect(app.scale == ReaderScale.fitWidth.rawValue)
        #expect(app.cropBorders == true)

        ReaderSessionSettings(scale: ReaderScale.original.rawValue, cropBorders: false).save(to: store, scope: "series")
        let resolved = ReaderSessionSettings.load(from: store, scope: "series").resolved(app)
        #expect(resolved.scale == ReaderScale.original.rawValue)
        #expect(resolved.cropBorders == false)
        #expect(ReaderSessionSettings.load(from: store, scope: "other").resolved(app).scale == ReaderScale.fitWidth.rawValue)

        // An unknown scale name is no override. Only the sheet's three choices survive: brightness is global
        // and a night light or spreads override from an older build has no control to clear it.
        let odd = ReaderSessionSettings(background: "gray", brightness: 0.5, spreads: false, nightLight: true, scale: "huge").clamped()
        #expect(odd.scale == nil)
        #expect(odd.sheetChoices == ReaderSessionSettings(background: "gray"))
        let kept = odd.sheetChoices.resolved(.default)
        #expect(kept.brightness == 1)
        #expect(kept.nightLight == false)
        #expect(kept.spreads == true)
        #expect(kept.background == "gray")
    }

    @Test func aSessionSavedBeforeScaleExistedStillLoads() {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        store.set(Data(#"{"background":"white","brightness":0.6}"#.utf8), forKey: ReaderSessionSettings.storageKey(scope: "old"))
        let loaded = ReaderSessionSettings.load(from: store, scope: "old")
        #expect(loaded.background == "white")
        #expect(loaded.brightness == 0.6)
        #expect(loaded.scale == nil)
        #expect(loaded.cropBorders == nil)
    }

    @Test func garbageSessionDataIsNoOverride() {
        let (store, name) = defaults()
        defer { store.removePersistentDomain(forName: name) }
        store.set(Data("nope".utf8), forKey: ReaderSessionSettings.storageKey(scope: "bad"))
        #expect(ReaderSessionSettings.load(from: store, scope: "bad") == ReaderSessionSettings())
    }
}
