import Foundation
import Testing
@testable import ReaderCore

@Suite struct ReaderTapZonesTests {
    @Test(arguments: [ReadingMode.ltr, .rtl, .vertical, .verticalPaged])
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
        for mode in [ReadingMode.ltr, .vertical, .verticalPaged] {
            #expect(ReaderTapZones.action(xFraction: 0.1, mode: mode) == .previous)
            #expect(ReaderTapZones.action(xFraction: 0.5, mode: mode) == .menu)
            #expect(ReaderTapZones.action(xFraction: 0.9, mode: mode) == .next)
            #expect(ReaderTapZones.hintSummary(mode: mode) == "Left, Previous. Center, Menu. Right, Next.")
        }
        #expect(ReaderTapZones.visualStep(for: .next, mode: .ltr) == 1)
        #expect(ReaderTapZones.visualStep(for: .previous, mode: .ltr) == -1)
        #expect(ReaderTapZones.visualStep(for: .next, mode: .vertical) == nil)
        #expect(ReaderTapZones.visualStep(for: .previous, mode: .verticalPaged) == nil)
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
        // The paged strip moves a whole page per tap.
        #expect(ReaderTapZones.scrolledOffset(current: 800, viewport: 800, content: 5000, forward: true, advance: 1) == 1600)
        #expect(ReaderTapZones.scrolledOffset(current: 800, viewport: 800, content: 5000, forward: false, advance: 1) == 0)
    }

    @Test func bothStripsCountAsVerticalAndTheLabelsMatchTheSheet() {
        #expect(ReadingMode.vertical.isVertical)
        #expect(ReadingMode.verticalPaged.isVertical)
        #expect(!ReadingMode.ltr.isVertical)
        #expect(!ReadingMode.rtl.isVertical)
        #expect(ReadingMode.vertical.label == "Webtoon")
        #expect(ReadingMode.verticalPaged.label == "Vertical")
        #expect(ReadingMode(rawValue: "vertical") == .vertical)
        #expect(ReaderScale.allCases.map(\.shortLabel) == ["Screen", "Width", "Original"])
    }

    @Test(arguments: [ReadingMode.ltr, .rtl, .vertical, .verticalPaged])
    func lShapeTurnsOnTheTopAndBottomBandsAndKeepsTheSidesInTheMiddle(mode: ReadingMode) {
        let zones = ReaderTapZones.zones(for: mode, layout: .lShape)
        #expect(zones.count == 5)
        for zone in zones {
            let x = (zone.minX + zone.maxX) / 2
            let y = (zone.minY + zone.maxY) / 2
            #expect(ReaderTapZones.action(xFraction: x, yFraction: y, mode: mode, layout: .lShape) == zone.action)
        }
        #expect(ReaderTapZones.action(xFraction: 0.9, yFraction: 0.1, mode: mode, layout: .lShape) == .previous)
        #expect(ReaderTapZones.action(xFraction: 0.1, yFraction: 0.9, mode: mode, layout: .lShape) == .next)
        #expect(ReaderTapZones.action(xFraction: 0.5, yFraction: 0.5, mode: mode, layout: .lShape) == .menu)
        let middleLeft = ReaderTapZones.action(xFraction: 0.1, yFraction: 0.5, mode: mode, layout: .lShape)
        #expect(middleLeft == ReaderTapZones.action(xFraction: 0.1, mode: mode))
    }

    @Test func lShapeAndOffHints() {
        #expect(
            ReaderTapZones.hintSummary(mode: .rtl, layout: .lShape)
                == "Top, Previous. Left, Next. Center, Menu. Right, Previous. Bottom, Next."
        )
        #expect(ReaderTapZones.hintSummary(mode: .ltr, layout: .off) == "Anywhere, Menu.")
    }

    @Test func offOpensTheMenuEverywhere() {
        for x in [0.05, 0.5, 0.95] {
            for y in [0.05, 0.5, 0.95] {
                #expect(ReaderTapZones.action(xFraction: x, yFraction: y, mode: .rtl, layout: .off) == .menu)
            }
        }
    }

    @Test func pageBordersFindPlainMarginsAndSkipFlatPages() {
        let width = 200, height = 30
        // White page, 3 rows top, 2 bottom, 4 columns left, 1 right; the rest is dark ink.
        var pixels = [UInt8](repeating: 250, count: width * height)
        for y in 3..<(height - 2) {
            for x in 4..<(width - 1) { pixels[y * width + x] = 20 }
        }
        #expect(PageBorders.insets(luminance: pixels, width: width, height: height)
            == PageBorders.Insets(top: 3, left: 4, bottom: 2, right: 1))

        // A few specks in the margin are scan noise, not ink.
        var speckled = pixels
        speckled[1 * width + 10] = 0
        #expect(PageBorders.insets(luminance: speckled, width: width, height: height)?.top == 3)

        #expect(PageBorders.insets(luminance: [UInt8](repeating: 250, count: width * height), width: width, height: height) == nil)
        let full = [UInt8](repeating: 20, count: width * height).enumerated().map { $0.offset == 0 ? UInt8(250) : $0.element }
        #expect(PageBorders.insets(luminance: full, width: width, height: height) == nil)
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
