import Foundation

/// The pink badge on a Library cover: chapters a refresh found since the series was last looked at, still unread.
///
/// A series keeps one number for it, its baseline: the chapter count from before a refresh added chapters. Nil means
/// caught up, nothing new. Opening the series page or reading it clears the baseline; a refresh that adds chapters to
/// a caught-up series sets it to the count from before them. Stores written before the baseline existed have none, so
/// no series turns pink on the first launch after an update.
public enum NewChapters {
    /// How many chapters the badge counts: those past the baseline, never more than are unread (chapters marked read
    /// from a series' page or another device leave it).
    public static func count(chapterCount: Int, baseline: Int?, unread: Int) -> Int {
        guard let baseline else { return 0 }
        return max(0, min(chapterCount - baseline, unread))
    }

    /// The baseline after a refresh changes the chapter count from `old` to `new`. One already set stays, so two
    /// refreshes before the series is opened add up. A caught-up series gets `old` when chapters were added; an unknown
    /// count before (0, the first answer for a series) or a shorter list sets none.
    public static func baseline(_ baseline: Int?, refreshedFrom old: Int, to new: Int) -> Int? {
        if let baseline { return baseline }
        guard old > 0, new > old else { return nil }
        return old
    }
}
