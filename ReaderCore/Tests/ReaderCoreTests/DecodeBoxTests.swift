import Testing
@testable import ReaderCore

@Suite struct DecodeBoxTests {
    @Test func aSquareBoxKeepsTheOldLongSideLimit() {
        #expect(DecodeBox.square(400).longSide(for: PixelSize(width: 1000, height: 2000)) == 400)
        #expect(DecodeBox.square(4000).longSide(for: PixelSize(width: 1000, height: 2000)) == 2000)
    }

    @Test func aTallStripPageKeepsItsFullWidth() {
        // 720 × 10000 webtoon page on a 1170 px wide screen: the old 8192 long-side cap left it 590 px wide.
        let strip = DecodeBox(width: 1170, height: nil)
        #expect(strip.longSide(for: PixelSize(width: 720, height: 10000)) == 10000)
    }

    @Test func aWidePageIsSizedByTheWidthItIsShownAt() {
        let strip = DecodeBox(width: 1170, height: nil)
        #expect(strip.longSide(for: PixelSize(width: 2340, height: 3000)) == 1500)
    }

    @Test func fitScreenDecodesToTheSideThatBinds() {
        // Phone portrait 430 × 932 pt at 3x; a 1:1.42 page is bound by the width, 1290 px.
        let box = DecodeBox.paged(width: 430, height: 932, displayScale: 3, perSlot: 1, scale: .fitScreen, crop: false)
        #expect(box.longSide(for: PixelSize(width: 2000, height: 2840)) == 1832)
    }

    @Test func spreadsSplitTheWidth() {
        let box = DecodeBox.paged(width: 1366, height: 1024, displayScale: 2, perSlot: 2, scale: .fitWidth, crop: false)
        #expect(box.width == 1366)
        #expect(box.height == nil)
    }

    @Test func originalAsksForTheImagesOwnPixels() {
        let box = DecodeBox.paged(width: 430, height: 932, displayScale: 3, perSlot: 1, scale: .original, crop: false)
        #expect(box.longSide(for: PixelSize(width: 1200, height: 5000)) == 5000)
    }

    @Test func theAreaCapBoundsHugePages() {
        let side = DecodeBox(width: nil, height: nil).longSide(for: PixelSize(width: 2000, height: 40000))
        let width = Double(side) * 2000 / 40000
        #expect(width * Double(side) <= DecodeBox.maxArea * 1.01)
        #expect(side < 40000)
    }

    @Test func nothingIsEnlarged() {
        #expect(DecodeBox(width: 5000, height: 5000).longSide(for: PixelSize(width: 800, height: 1200)) == 1200)
    }

    @Test func keysTellUnboundedSidesApart() {
        #expect(DecodeBox(width: 1170, height: nil).key == "1170xany")
        #expect(DecodeBox.square(400).key == "400x400")
    }
}
