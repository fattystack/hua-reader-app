import Foundation

/// Which page of a streamed chapter to download next, and when a downloaded page may be shown.
public enum PageFetchOrder {
    /// The first page from `reader` onward that `isDone` doesn't cover; once every page ahead is done, the nearest page
    /// behind. So from page 5 the order is 5, 6, 7, 8, 9, 4, 3, 2, 1, 0: pages fill in in reading order rather than
    /// jumping back and forth. The pick is made again each time a download slot frees up, so a swipe back to page 4
    /// makes page 4 the next one fetched.
    /// A plain scan: a chapter has a few hundred pages at most.
    public static func next(reader: Int, count: Int, isDone: (Int) -> Bool) -> Int? {
        guard count > 0 else { return nil }
        let reader = min(max(0, reader), count - 1)
        if let ahead = (reader..<count).first(where: { !isDone($0) }) { return ahead }
        return (0..<reader).reversed().first(where: { !isDone($0) })
    }

    /// Whether a downloaded page may be shown while `inFlight` pages are still downloading: not while a page between
    /// the reader and it (the reader's own page included) is still on its way. Several pages download at once and
    /// finish in any order, so without this page 7 could appear before page 6.
    public static func mayShow(_ index: Int, reader: Int, inFlight: Set<Int>) -> Bool {
        if index >= reader {
            return !inFlight.contains(where: { $0 >= reader && $0 < index })
        }
        return !inFlight.contains(where: { $0 > index && $0 <= reader })
    }
}
