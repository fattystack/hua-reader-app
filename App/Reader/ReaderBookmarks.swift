import ReaderCore
import SwiftUI

/// The reader's bookmark taps, held until it leaves the chapter (`HeldBookmarks`). A class that nothing observes: the
/// bookmark button changes it in place and redraws only itself, so a tap never redraws the reader, its pages or its
/// bars. The reader reads it when it writes the taps and when it builds the settings sheet's bookmark list.
@MainActor
final class BookmarkHold {
    private var held = HeldBookmarks()

    func shown(chapterID: UUID, saved: [Int]) -> [Int] {
        held.shown(chapterID: chapterID, saved: saved)
    }

    func toggle(page: Int, chapterID: UUID, saved: [Int]) {
        held.toggle(page: page, chapterID: chapterID, saved: saved)
    }

    /// Empties the hold and returns what to write; see `HeldBookmarks.take`.
    func take(saved: (UUID) -> [Int]?) -> [UUID: [Int]] {
        held.take(saved: saved)
    }
}

/// The bookmark disc in the reader's bar: on or off for the page on screen, swapped at once with no animation. Its
/// own redraw counter is the only state a tap changes, so a tap redraws this button and nothing around it.
struct ReaderBookmarkButton: View {
    let hold: BookmarkHold
    let chapterID: UUID
    /// The chapter's stored bookmarks; the held taps sit on top of them.
    let saved: [Int]
    let page: Int
    @State private var taps = 0

    var body: some View {
        let _ = taps
        let on = hold.shown(chapterID: chapterID, saved: saved).contains(page)
        ChromeIconButton(
            symbol: on ? "bookmark.fill" : "bookmark",
            label: on ? "Remove bookmark" : "Bookmark page",
            tint: on ? Theme.accent : .white,
            bare: true
        ) {
            hold.toggle(page: page, chapterID: chapterID, saved: saved)
            taps += 1
        }
        .contentTransition(.identity)
        .transaction { $0.animation = nil }
        .padding(8)
        .readerBarSurface(Circle())
    }
}
