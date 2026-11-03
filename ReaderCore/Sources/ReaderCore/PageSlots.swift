/// Slot math for the paged reader: a slot is one page, or two on iPad spreads.
/// A page on screen is a run of source pages: one, or the pieces `PageJoin` put back together. Page numbers going in and
/// out are source pages, so progress, bookmarks and server sync never see the joins.
public struct PageSlots: Sendable, Equatable {
    /// Source pages.
    public let count: Int
    public let perSlot: Int
    /// The pages on screen, as runs of source pages covering `0..<count` in order.
    public let groups: [Range<Int>]

    public init(count: Int, perSlot: Int) {
        self.init(groups: PageJoin.single(count: count), perSlot: perSlot)
    }

    /// `groups` must cover the source pages in order with no gaps, as `PageJoin.groups` returns them.
    public init(groups: [Range<Int>], perSlot: Int) {
        self.groups = groups
        count = groups.last?.upperBound ?? 0
        self.perSlot = max(1, perSlot)
    }

    public var slotCount: Int { (groups.count + perSlot - 1) / perSlot }

    /// The pages on screen in `slot`, as indexes into `groups`. Empty past the last slot.
    public func groupIndexes(inSlot slot: Int) -> Range<Int> {
        let start = min(max(0, slot) * perSlot, groups.count)
        return start..<min(start + perSlot, groups.count)
    }

    /// The page on screen that holds source page `page`, clamped to the first and last.
    public func group(of page: Int) -> Int {
        guard !groups.isEmpty else { return 0 }
        var low = 0
        var high = groups.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if groups[mid].lowerBound <= page { low = mid } else { high = mid - 1 }
        }
        return low
    }

    public func slot(of page: Int) -> Int {
        min(max(0, group(of: page) / perSlot), max(0, slotCount - 1))
    }

    /// Where the reader is, by source page: `first` and `last` are the 1-based source pages on screen and differ on a
    /// page a source cut into pieces (joined back into one) or a two-page spread; `total` is the source page count.
    /// The total is not the number of pages shown: joins are only found as page sizes arrive, and while a chapter
    /// downloads a count of shown pages would keep shrinking (25, then 23, then 21) under the reader.
    public struct Position: Sendable, Equatable {
        public let first: Int
        public let last: Int
        public let total: Int

        public init(first: Int, last: Int, total: Int) {
            self.first = first
            self.last = last
            self.total = total
        }

        /// "4 / 31", or "4–5 / 31" on a joined page or a spread.
        public var label: String {
            first == last ? "\(first) / \(total)" : "\(first)–\(last) / \(total)"
        }
    }

    /// The counter for the slot that holds source page `page`.
    public func position(of page: Int) -> Position {
        let indexes = groupIndexes(inSlot: slot(of: page))
        guard let first = indexes.first, let last = indexes.last else { return Position(first: 1, last: 1, total: 1) }
        return Position(first: groups[first].lowerBound + 1, last: groups[last].upperBound, total: max(count, 1))
    }

    /// The page recorded once a slot is on screen: its last source page, so the final spread reports the final page
    /// and the comic can reach Finished.
    public func settledPage(slot: Int) -> Int {
        let indexes = groupIndexes(inSlot: min(max(0, slot), max(0, slotCount - 1)))
        guard let last = indexes.last else { return 0 }
        return groups[last].upperBound - 1
    }
}
