import Testing
@testable import ReaderCore

@Suite struct PageJoinTests {
    private func page(_ width: Int, _ height: Int) -> PixelSize? { PixelSize(width: width, height: height) }

    @Test func aPageCutIntoATopAndAStripIsJoined() {
        // A source served page 3 as 1000 × 1247 and its last 170 px as a strip of its own.
        let sizes = [page(1000, 1420), page(1000, 1420), page(1000, 1247), page(1000, 170), page(1000, 1420), page(1000, 1420)]
        #expect(PageJoin.groups(sizes) == [0..<1, 1..<2, 2..<4, 4..<5, 5..<6])
    }

    @Test func aChapterWhereEveryPageWasCutStillJoins() {
        // No whole page to measure: the pieces are left out and the shape falls back to B5.
        let sizes = [page(900, 1125), page(900, 150), page(900, 1125), page(900, 160), page(900, 1125), page(900, 140)]
        #expect(PageJoin.groups(sizes) == [0..<2, 2..<4, 4..<6])
    }

    @Test func aChapterCutJustShortOfEachPageJoins() {
        // Every page cut at 1390 px with the page number left in a thin strip: 1.39 alone was taken for a whole page
        // against the B5 fallback, so in spreads the strip sat beside its own top as a page of its own.
        let sizes = [page(1000, 1390), page(1000, 95), page(1000, 1390), page(1000, 90), page(1000, 1390), page(1000, 100)]
        #expect(PageJoin.groups(sizes) == [0..<2, 2..<4, 4..<6])
    }

    @Test func aTopCutJustShortOfTheChaptersPagesJoins() {
        let sizes = [page(1000, 1490), page(1000, 1490), page(1000, 1390), page(1000, 100), page(1000, 1490)]
        #expect(PageJoin.groups(sizes) == [0..<1, 1..<2, 2..<4, 4..<5])
    }

    @Test func aPageCutInThreeIsJoined() {
        let sizes = [page(800, 1136), page(800, 480), page(800, 480), page(800, 176), page(800, 1136)]
        #expect(PageJoin.groups(sizes) == [0..<1, 1..<4, 4..<5])
    }

    @Test func aWholePageKeepsTheBannerUnderItApart() {
        // A credits banner the width of the last page is not part of it: the page is whole by itself.
        let sizes = [page(1000, 1420), page(1000, 1420), page(1000, 1420), page(1000, 250)]
        #expect(PageJoin.groups(sizes) == PageJoin.single(count: 4))
    }

    @Test func twoSpreadsInARowStayApart() {
        // Each spread is as flat as half a page, but neither is a strip.
        let sizes = [page(1000, 1420), page(2000, 1420), page(2000, 1420), page(1000, 1420)]
        #expect(PageJoin.groups(sizes) == PageJoin.single(count: 4))
    }

    @Test func piecesOfDifferentWidthsStayApart() {
        let sizes = [page(1000, 1247), page(1200, 170), page(1000, 1420)]
        #expect(PageJoin.groups(sizes) == PageJoin.single(count: 3))
    }

    @Test func aPieceWhoseSizeIsNotKnownYetStaysApart() {
        let sizes: [PixelSize?] = [page(1000, 1247), nil, page(1000, 1420)]
        #expect(PageJoin.groups(sizes) == PageJoin.single(count: 3))
        #expect(PageJoin.groups([page(1000, 1247), page(1000, 0)]) == PageJoin.single(count: 2))
    }

    @Test func piecesTooTallTogetherStayApart() {
        // 1.3 + 0.45 is well past the chapter's 1.42 page.
        let sizes = [page(1000, 1420), page(1000, 1420), page(1000, 1420), page(1000, 1300), page(1000, 450)]
        #expect(PageJoin.groups(sizes) == PageJoin.single(count: 5))
    }

    @Test func theChaptersOwnPageShapeIsTheMeasure() {
        // US comic pages, 1.54 tall: a 1.36 top and a 0.18 strip make one of them.
        let sizes = [page(1000, 1540), page(1000, 1540), page(1000, 1540), page(1000, 1360), page(1000, 180)]
        #expect(PageJoin.groups(sizes) == [0..<1, 1..<2, 2..<3, 3..<5])
    }

    @Test func emptyAndSingle() {
        #expect(PageJoin.groups([]).isEmpty)
        #expect(PageJoin.groups([page(1000, 170)]) == [0..<1])
        #expect(PageJoin.single(count: 0).isEmpty)
        #expect(PageJoin.single(count: 3) == [0..<1, 1..<2, 2..<3])
    }
}

@Suite struct JoinedPageSlotsTests {
    @Test func aJoinedPageIsOneSlotAndSettlesOnItsLastPiece() {
        let slots = PageSlots(groups: [0..<1, 1..<3, 3..<4], perSlot: 1)
        #expect(slots.count == 4)
        #expect(slots.slotCount == 3)
        #expect(slots.slot(of: 1) == 1)
        #expect(slots.slot(of: 2) == 1)
        #expect(slots.slot(of: 3) == 2)
        #expect(slots.settledPage(slot: 1) == 2)
        #expect(slots.settledPage(slot: 2) == 3)
    }

    @Test func spreadsPairPagesOnScreen() {
        let slots = PageSlots(groups: [0..<1, 1..<3, 3..<4], perSlot: 2)
        #expect(slots.slotCount == 2)
        #expect(slots.groupIndexes(inSlot: 0) == 0..<2)
        #expect(slots.groupIndexes(inSlot: 1) == 2..<3)
        #expect(slots.settledPage(slot: 0) == 2)
        #expect(slots.slot(of: 3) == 1)
    }

    @Test func theCounterNumbersSourcePagesWithAStableTotal() {
        let joined = PageSlots(groups: [0..<1, 1..<3, 3..<4], perSlot: 1)
        #expect(joined.position(of: 0).label == "1 / 4")
        #expect(joined.position(of: 2).label == "2–3 / 4")
        #expect(joined.position(of: 3).label == "4 / 4")
        // Joins found as sizes arrive don't change the total.
        #expect(PageSlots(count: 4, perSlot: 1).position(of: 3).label == joined.position(of: 3).label)
        let joinedSpread = PageSlots(groups: [0..<2, 2..<3, 3..<4], perSlot: 2)
        #expect(joinedSpread.position(of: 0).label == "1–3 / 4")
        let spread = PageSlots(groups: PageJoin.single(count: 5), perSlot: 2)
        #expect(spread.position(of: 1).label == "1–2 / 5")
        #expect(spread.position(of: 4).label == "5 / 5")
        #expect(PageSlots(count: 0, perSlot: 1).position(of: 0).label == "1 / 1")
    }

    @Test func pagesOutsideTheChapterClamp() {
        let slots = PageSlots(groups: [0..<2, 2..<3], perSlot: 1)
        #expect(slots.group(of: -4) == 0)
        #expect(slots.group(of: 99) == 1)
        #expect(slots.slot(of: 99) == 1)
        #expect(slots.settledPage(slot: -1) == 1)
        #expect(slots.settledPage(slot: 9) == 2)
        #expect(slots.groupIndexes(inSlot: 5).isEmpty)
    }

    @Test func noPagesIsSlotZero() {
        let slots = PageSlots(groups: [], perSlot: 2)
        #expect(slots.count == 0)
        #expect(slots.slotCount == 0)
        #expect(slots.slot(of: 3) == 0)
        #expect(slots.settledPage(slot: 0) == 0)
    }

    @Test func countOnlyMatchesOnePagePerGroup() {
        #expect(PageSlots(count: 5, perSlot: 2) == PageSlots(groups: PageJoin.single(count: 5), perSlot: 2))
    }
}
