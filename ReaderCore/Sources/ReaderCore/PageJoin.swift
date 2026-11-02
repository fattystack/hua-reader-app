import Foundation

/// Some sites cut a tall page into pieces: the page down to a fixed height, then the rest as a thin strip under it,
/// each a separate image. Scroll reading stacks them anyway, but paged reading would give every piece a page of its
/// own, so the paged reader puts them back together.
/// Only what is plainly one cut page is joined: pieces of the same width, one of them a strip flatter than any page or
/// two-page spread, together the shape of the chapter's other pages, and closer to it than the tallest piece alone.
public enum PageJoin {
    /// On unless turned off in More > Reader.
    public static let enabledKey = "readerJoinSplitPages"

    /// Height over width below which an image is a strip: flatter than any page, and than a two-page spread (about 0.7).
    static let stripAspect = 0.5
    /// The page shape when the chapter has too few whole pages to measure: B5, the usual manga page.
    static let defaultPageAspect = 1.42
    /// Images this shape count as whole pages when measuring the chapter. Webtoon strips and spreads fall outside.
    static let wholePageAspects = 1.2...2.0
    /// How far the joined pieces may be from the chapter's page shape.
    static let tolerance = 0.12
    /// A page is cut into at most this many pieces.
    static let maxPieces = 4

    /// Display pages as runs of source pages, in order and covering every page once. A run of more than one page is
    /// drawn as one page, top to bottom. A page whose size is not known (nil or zero) stays on its own until it is.
    public static func groups(_ sizes: [PixelSize?]) -> [Range<Int>] {
        let aspects = sizes.map { size -> Double? in
            guard let size, size.width > 0, size.height > 0 else { return nil }
            return Double(size.height) / Double(size.width)
        }
        let page = pageAspect(sizes: sizes, aspects: aspects)
        var groups: [Range<Int>] = []
        groups.reserveCapacity(sizes.count)
        var start = 0
        while start < sizes.count {
            let end = joinedEnd(from: start, sizes: sizes, aspects: aspects, page: page) ?? start + 1
            groups.append(start..<end)
            start = end
        }
        return groups
    }

    /// One display page per source page: what paged reading shows when joining is off.
    public static func single(count: Int) -> [Range<Int>] {
        (0..<max(0, count)).map { $0..<($0 + 1) }
    }

    /// The chapter's page shape: the median of its whole pages. Pieces are left out (an image beside a strip of its
    /// width). With too few whole pages, as when a source cut every page at one height, a top piece and the strip
    /// under it count as one page too, so the shape is the cut pages' own rather than a guess. Failing that, B5.
    static func pageAspect(sizes: [PixelSize?], aspects: [Double?]) -> Double {
        var whole: [Double] = []
        var cut: [Double] = []
        for index in aspects.indices {
            guard let aspect = aspects[index] else { continue }
            if index > 0, aspect < stripAspect, let above = aspects[index - 1], above >= stripAspect,
               sameWidth(sizes[index - 1], sizes[index]), wholePageAspects.contains(above + aspect) {
                cut.append(above + aspect)
            }
            guard wholePageAspects.contains(aspect) else { continue }
            let besideStrip = [index - 1, index + 1].contains { other in
                guard aspects.indices.contains(other), let neighbor = aspects[other], neighbor < stripAspect else { return false }
                return sameWidth(sizes[index], sizes[other])
            }
            if !besideStrip { whole.append(aspect) }
        }
        let measured = whole.count >= 3 ? whole : whole + cut
        guard measured.count >= 3 else { return defaultPageAspect }
        return measured.sorted()[measured.count / 2]
    }

    /// The end (exclusive) of the pieces from `start` on that make one page, or nil when `start` does not begin a cut page.
    static func joinedEnd(from start: Int, sizes: [PixelSize?], aspects: [Double?], page: Double) -> Int? {
        var total = 0.0
        var tallest = 0.0
        var hasStrip = false
        for index in start..<min(sizes.count, start + maxPieces) {
            guard let aspect = aspects[index], sameWidth(sizes[start], sizes[index]) else { return nil }
            total += aspect
            tallest = max(tallest, aspect)
            hasStrip = hasStrip || aspect < stripAspect
            if total > page * (1 + tolerance) { return nil }
            if index > start, hasStrip, total >= page * (1 - tolerance) {
                // A piece that is already the page's shape is a whole page, and the strip under it (a banner) is not
                // part of it. A top piece cut just short of a page still joins: the two are nearer the page than it is.
                return abs(total - page) < abs(tallest - page) ? index + 1 : nil
            }
        }
        return nil
    }

    /// The pieces of one cut page are the same width; a pixel or two of rounding is allowed.
    static func sameWidth(_ a: PixelSize?, _ b: PixelSize?) -> Bool {
        guard let a, let b, a.width > 0, b.width > 0 else { return false }
        return abs(a.width - b.width) <= max(2, max(a.width, b.width) / 100)
    }
}
