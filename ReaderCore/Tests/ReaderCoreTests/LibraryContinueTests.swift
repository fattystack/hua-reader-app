import Foundation
import Testing
@testable import ReaderCore

@Suite struct LibraryContinueTests {
    private func candidate(_ id: String, read: TimeInterval?, finished: Bool = false, hidden: TimeInterval? = nil) -> ContinueCandidate {
        ContinueCandidate(
            id: id, lastReadAt: read.map(Date.init(timeIntervalSince1970:)), finished: finished,
            hiddenAt: hidden.map(Date.init(timeIntervalSince1970:))
        )
    }

    @Test func picksTheMostRecentUnfinishedItem() {
        let pick = LibraryContinue.pick([
            candidate("old", read: 10), candidate("newest-finished", read: 40, finished: true),
            candidate("recent", read: 30), candidate("unread", read: nil),
        ])
        #expect(pick?.id == "recent")
    }

    @Test func hiddenItemsStayOffTheCardUntilReadAgain() {
        #expect(LibraryContinue.pick([candidate("hidden", read: 10, hidden: 20)]) == nil)
        #expect(LibraryContinue.pick([candidate("back", read: 30, hidden: 20)])?.id == "back")
    }

    @Test func nothingInProgressGivesNoCard() {
        #expect(LibraryContinue.pick([]) == nil)
        #expect(LibraryContinue.pick([candidate("done", read: 5, finished: true), candidate("new", read: nil)]) == nil)
    }

    @Test func pagesLeftText() {
        #expect(LibraryContinue.pagesLeftText(8) == "8 pages left")
        #expect(LibraryContinue.pagesLeftText(1) == "1 page left")
        #expect(LibraryContinue.pagesLeftText(0) == nil)
    }

    @Test func badgeShowsOnlyForUpdatesNewerThanTheLastVisit() {
        let found = Date(timeIntervalSince1970: 100)
        #expect(UpdateFeed.hasUnseen(newestFoundAt: found, seenAt: nil))
        #expect(UpdateFeed.hasUnseen(newestFoundAt: found, seenAt: Date(timeIntervalSince1970: 50)))
        #expect(!UpdateFeed.hasUnseen(newestFoundAt: found, seenAt: Date(timeIntervalSince1970: 100)))
        #expect(!UpdateFeed.hasUnseen(newestFoundAt: nil, seenAt: nil))
    }

    @Test func captionNamesTheCheckAndTheUnreadCount() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(UpdateFeed.caption(checkedAt: nil, now: now, unread: 3) == nil)
        #expect(UpdateFeed.caption(checkedAt: now.addingTimeInterval(-10), now: now, unread: 0) == "Checked just now")
        #expect(UpdateFeed.caption(checkedAt: now.addingTimeInterval(-10), now: now, unread: 6) == "Checked just now · 6 new")
        let older = UpdateFeed.caption(checkedAt: now.addingTimeInterval(-720), now: now, unread: 6) ?? ""
        #expect(older.hasPrefix("Checked 12 min ago"))
        #expect(older.hasSuffix(" · 6 new"))
    }
}
