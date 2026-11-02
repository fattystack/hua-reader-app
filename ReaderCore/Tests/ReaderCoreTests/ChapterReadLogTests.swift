import Foundation
import Testing
@testable import ReaderCore

@Suite struct ChapterReadLogTests {
    /// The report: reading chapter 877 marked 876 and everything before it read. Each chapter now stands alone.
    @Test func readingAChapterLeavesTheOnesBeforeItUnread() {
        var log = ChapterReadLog()
        log.record("ch-877", page: 0, pageCount: 22)
        #expect(log.status(of: "ch-877") == ChapterReadStatus(read: .inProgress, position: ChapterPagePosition(page: 0, count: 22)))
        #expect(log.status(of: "ch-876") == .unread)
        #expect(log.status(of: "ch-1") == .unread)

        log.record("ch-877", page: 21, pageCount: 22)
        #expect(log.status(of: "ch-877").read == .read)
        #expect(log.status(of: "ch-876") == .unread)
    }

    @Test func theChapterInProgressSaysWhichPageOfHowMany() {
        var log = ChapterReadLog()
        log.record("a", page: 13, pageCount: 22)
        #expect(log.status(of: "a").position?.text == "Page 14 of 22")
        // A visit that does not know the count keeps the one noted before.
        log.record("a", page: 15, pageCount: 0)
        #expect(log.status(of: "a").position == ChapterPagePosition(page: 15, count: 22))
        // Never known: just the page.
        log.record("b", page: 2, pageCount: 0)
        #expect(log.status(of: "b").position?.text == "Page 3")
        #expect(log.status(of: "b").read == .inProgress)
    }

    @Test func aReadChapterStaysReadWhenOpenedAgain() {
        var log = ChapterReadLog()
        log.record("a", page: 9, pageCount: 10)
        let reopened = log.record("a", page: 0, pageCount: 10)
        #expect(reopened == false)
        #expect(log.status(of: "a") == ChapterReadStatus(read: .read))
        #expect(log.pages.isEmpty)
    }

    @Test func recordSaysWhetherAnythingChanged() {
        var log = ChapterReadLog()
        let first = log.record("a", page: 3, pageCount: 10)
        let same = log.record("a", page: 3, pageCount: 10)
        let turned = log.record("a", page: 4, pageCount: 10)
        #expect(first)
        #expect(same == false)
        #expect(turned)
    }

    @Test func markReadAndUnreadTouchOnlyTheChaptersGiven() {
        var log = ChapterReadLog()
        log.record("b", page: 2, pageCount: 10)
        let marked = log.markRead(["a", "b"])
        #expect(marked)
        #expect(log.status(of: "a").read == .read)
        #expect(log.status(of: "b") == ChapterReadStatus(read: .read))
        #expect(log.status(of: "c") == .unread)
        let markedAgain = log.markRead(["a"])
        #expect(markedAgain == false)

        let unmarked = log.markUnread(["b"])
        #expect(unmarked)
        #expect(log.status(of: "b") == .unread)
        #expect(log.status(of: "a").read == .read)
        let unmarkedUnread = log.markUnread(["c"])
        #expect(unmarkedUnread == false)
    }

    @Test func storedFormRoundTripsAndIsStable() {
        var log = ChapterReadLog()
        log.markRead(["z", "a", "m"])
        log.record("p", page: 4, pageCount: 30)
        log.record("q", page: 1, pageCount: 0)
        #expect(log.storedRead == ["a", "m", "z"])
        let again = ChapterReadLog(storedRead: log.storedRead, storedPages: log.storedPages)
        #expect(again == log)
        #expect(again.storedPages == log.storedPages)
        #expect(ChapterReadLog().storedPages == nil)
        #expect(ChapterReadLog().isEmpty)
        // Unreadable pages are dropped rather than failing the whole log.
        let damaged = ChapterReadLog(storedRead: ["a"], storedPages: Data("not json".utf8))
        #expect(damaged.status(of: "a").read == .read)
        #expect(damaged.pages.isEmpty)
        // A chapter both read and part way is read.
        #expect(ChapterReadLog(read: ["a"], pages: ["a": ChapterPagePosition(page: 1, count: 5)]).pages.isEmpty)
    }

    @Test func aDownloadedCopyKeepsItsOwnProgress() {
        let unopened = ChapterReadStatus(copyLastPage: 0, pageCount: 20, opened: false)
        let reading = ChapterReadStatus(copyLastPage: 4, pageCount: 20, opened: true)
        let finished = ChapterReadStatus(copyLastPage: 19, pageCount: 20, opened: true)
        #expect(unopened == .unread)
        #expect(reading == ChapterReadStatus(read: .inProgress, position: ChapterPagePosition(page: 4, count: 20)))
        #expect(finished == ChapterReadStatus(read: .read))
        // The last page counts exactly: one page short is still in progress.
        #expect(ChapterReadStatus(copyLastPage: 198, pageCount: 200, opened: true).read == .inProgress)

        let streamed = ChapterReadStatus(read: .inProgress, position: ChapterPagePosition(page: 2, count: 20))
        #expect(streamed.merged(withCopy: nil) == streamed)
        #expect(streamed.merged(withCopy: unopened) == streamed)
        #expect(streamed.merged(withCopy: reading) == reading)
        #expect(streamed.merged(withCopy: finished).read == .read)
        #expect(ChapterReadStatus(read: .read).merged(withCopy: reading).read == .read)
        #expect(ChapterReadStatus.unread.merged(withCopy: unopened) == .unread)
    }

    @Test func onlyAChapterInProgressHasAPage() {
        #expect(ChapterReadStatus(read: .read, position: ChapterPagePosition(page: 3, count: 9)).position == nil)
        #expect(ChapterReadStatus(read: .unread, position: ChapterPagePosition(page: 3, count: 9)).position == nil)
        #expect(ChapterPagePosition(page: -2, count: -1) == ChapterPagePosition(page: 0, count: 0))
    }
}
