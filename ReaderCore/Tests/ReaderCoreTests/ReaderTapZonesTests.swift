import Foundation
import Testing
@testable import ReaderCore

@Suite struct ReaderTapZonesTests {
    @Test(arguments: [ReadingMode.ltr, .rtl, .vertical])
    func bandsTileTheWidthAndMatchTheHitTest(mode: ReadingMode) {
        let zones = ReaderTapZones.zones(for: mode)
        #expect(zones.count == 3)
        #expect(zones[1].action == .menu)
        #expect(zones[0].minX == 0)
        #expect(zones[0].maxX == zones[1].minX)
        #expect(zones[1].maxX == zones[2].minX)
        #expect(zones[2].maxX == 1)
        for zone in zones {
            let sample = (zone.minX + zone.maxX) / 2
            #expect(ReaderTapZones.action(xFraction: sample, mode: mode) == zone.action)
        }
    }

    @Test func rightToLeftPutsNextOnTheLeft() {
        #expect(ReaderTapZones.action(xFraction: 0.1, mode: .rtl) == .next)
        #expect(ReaderTapZones.action(xFraction: 0.5, mode: .rtl) == .menu)
        #expect(ReaderTapZones.action(xFraction: 0.9, mode: .rtl) == .previous)
        #expect(ReaderTapZones.visualStep(for: .next, mode: .rtl) == -1)
        #expect(ReaderTapZones.visualStep(for: .previous, mode: .rtl) == 1)
        #expect(ReaderTapZones.hintSummary(mode: .rtl) == "Left, Next. Center, Menu. Right, Previous.")
    }

    @Test func leftToRightAndVerticalPutNextOnTheRight() {
        for mode in [ReadingMode.ltr, .vertical] {
            #expect(ReaderTapZones.action(xFraction: 0.1, mode: mode) == .previous)
            #expect(ReaderTapZones.action(xFraction: 0.5, mode: mode) == .menu)
            #expect(ReaderTapZones.action(xFraction: 0.9, mode: mode) == .next)
            #expect(ReaderTapZones.hintSummary(mode: mode) == "Left, Previous. Center, Menu. Right, Next.")
        }
        #expect(ReaderTapZones.visualStep(for: .next, mode: .ltr) == 1)
        #expect(ReaderTapZones.visualStep(for: .previous, mode: .ltr) == -1)
        #expect(ReaderTapZones.visualStep(for: .next, mode: .vertical) == nil)
        #expect(ReaderTapZones.visualStep(for: .menu, mode: .ltr) == nil)
    }

    @Test func boundariesBelongToTheMenu() {
        #expect(ReaderTapZones.action(xFraction: ReaderTapZones.menuStart, mode: .ltr) == .menu)
        #expect(ReaderTapZones.action(xFraction: ReaderTapZones.menuEnd, mode: .ltr) == .menu)
        #expect(ReaderTapZones.action(xFraction: ReaderTapZones.menuStart - 0.001, mode: .ltr) == .previous)
        #expect(ReaderTapZones.action(xFraction: ReaderTapZones.menuEnd + 0.001, mode: .rtl) == .previous)
    }

    @Test func outOfRangePointsClampAndAZoomedPageAlwaysOpensTheMenu() {
        #expect(ReaderTapZones.action(xFraction: -1, mode: .ltr) == .previous)
        #expect(ReaderTapZones.action(xFraction: 4, mode: .ltr) == .next)
        #expect(ReaderTapZones.action(xFraction: .nan, mode: .rtl) == .menu)
        for mode in ReadingMode.allCases {
            #expect(ReaderTapZones.action(xFraction: 0.05, mode: mode, zoomed: true) == .menu)
            #expect(ReaderTapZones.action(xFraction: 0.95, mode: mode, zoomed: true) == .menu)
        }
    }

    @Test func verticalTapMovesThreeQuartersOfTheViewportAndStopsAtTheEnds() {
        #expect(ReaderTapZones.verticalAdvanceFraction == 0.75)
        #expect(ReaderTapZones.scrolledOffset(current: 0, viewport: 800, content: 5000, forward: true) == 600)
        #expect(ReaderTapZones.scrolledOffset(current: 600, viewport: 800, content: 5000, forward: false) == 0)
        #expect(ReaderTapZones.scrolledOffset(current: 100, viewport: 800, content: 5000, forward: false) == 0)
        let limit = 5000.0 - 800.0
        #expect(ReaderTapZones.scrolledOffset(current: limit - 10, viewport: 800, content: 5000, forward: true) == limit)
        #expect(ReaderTapZones.scrolledOffset(current: 40, viewport: 800, content: 200, forward: true) == 0)
        #expect(ReaderTapZones.scrolledOffset(current: -30, viewport: 800, content: 5000, forward: true) == 570)
    }

    @Test func hintShowsUntilItIsMarkedSeen() {
        let name = "ReaderTapHint.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(ReaderTapHint.shouldShow(in: defaults))
        ReaderTapHint.markSeen(in: defaults)
        #expect(ReaderTapHint.shouldShow(in: defaults) == false)
        #expect(defaults.bool(forKey: ReaderTapHint.seenKey))
    }
}
