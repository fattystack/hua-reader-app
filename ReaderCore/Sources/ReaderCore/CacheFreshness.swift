import Foundation

/// When a saved list (a series' chapters, a novel's chapters, a server's books) is shown as it is, and when the source is
/// asked again. Saved series open from the device; only a pull to refresh, the Updates check, or a list this old asks.
public enum CacheFreshness {
    /// How long a saved list is shown without asking the source again.
    public static let maxAge: TimeInterval = 12 * 60 * 60

    /// True when the source should be asked: the user asked (`forced`), nothing was saved (`fetchedAt` nil), the list is
    /// older than `maxAge`, or the clock moved back past the save.
    public static func needsRefresh(fetchedAt: Date?, forced: Bool = false, now: Date = .now, maxAge: TimeInterval = maxAge) -> Bool {
        guard !forced, let fetchedAt else { return true }
        let age = now.timeIntervalSince(fetchedAt)
        return age < 0 || age >= maxAge
    }
}
