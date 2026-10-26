/// Slot math for the paged reader: a slot is one page, or two on iPad spreads.
public struct PageSlots: Sendable, Equatable {
    public let count: Int
    public let perSlot: Int

    public init(count: Int, perSlot: Int) {
        self.count = max(0, count)
        self.perSlot = max(1, perSlot)
    }

    public var slotCount: Int { (count + perSlot - 1) / perSlot }

    public func slot(of page: Int) -> Int {
        min(max(0, page / perSlot), max(0, slotCount - 1))
    }

    /// The page recorded once a slot is on screen: its last page, so the final
    /// spread reports the final page and the comic can reach Finished.
    public func settledPage(slot: Int) -> Int {
        min(max(0, slot) * perSlot + perSlot - 1, max(0, count - 1))
    }
}
