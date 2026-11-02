import Foundation

/// Which page of a streamed chapter to download next.
public enum PageFetchOrder {
    /// The page nearest `reader` that `isDone` doesn't cover, looking ahead first: a page behind the reader counts
    /// twice its distance, and a tie goes to the page ahead. So from page 5 the order is 5, 6, 7, 4, 8, 9, 3, …
    /// A plain scan: a chapter has a few hundred pages at most.
    public static func next(reader: Int, count: Int, isDone: (Int) -> Bool) -> Int? {
        guard count > 0 else { return nil }
        let reader = min(max(0, reader), count - 1)
        var best: Int?
        var bestCost = Int.max
        for index in 0..<count where !isDone(index) {
            let cost = index >= reader ? index - reader : 2 * (reader - index)
            if cost < bestCost || (cost == bestCost && index > reader) {
                best = index
                bestCost = cost
            }
        }
        return best
    }
}
