import Foundation
import Testing
@testable import ReaderCore

@Suite struct LibraryRefreshPolicyTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aNewChapterCountIsSaved() {
        #expect(LibraryRefreshPolicy.change(for: .chapters(12), chapterCount: 10, serverAnswered: true) == .chapterCount(12))
        // Fewer chapters too: the server took some away.
        #expect(LibraryRefreshPolicy.change(for: .chapters(8), chapterCount: 10, serverAnswered: true) == .chapterCount(8))
        // The root failing doesn't matter when the series itself answered.
        #expect(LibraryRefreshPolicy.change(for: .chapters(12), chapterCount: 10, serverAnswered: false) == .chapterCount(12))
    }

    @Test func theSameCountChangesNothing() {
        #expect(LibraryRefreshPolicy.change(for: .chapters(10), chapterCount: 10, serverAnswered: true) == .none)
    }

    @Test func noChaptersKeepsTheCount() {
        #expect(LibraryRefreshPolicy.change(for: .chapters(0), chapterCount: 10, serverAnswered: true) == .none)
    }

    @Test func aMissingSeriesLeavesOnlyWhenTheServerAnswered() {
        #expect(LibraryRefreshPolicy.change(for: .missing, chapterCount: 10, serverAnswered: true) == .remove)
        #expect(LibraryRefreshPolicy.change(for: .missing, chapterCount: 10, serverAnswered: false) == .none)
    }

    @Test func aFailureChangesNothing() {
        #expect(LibraryRefreshPolicy.change(for: .failed, chapterCount: 10, serverAnswered: true) == .none)
    }

    @Test func onlyNotFoundAndGoneAreMissing() {
        #expect(LibraryRefreshPolicy.answer(forStatus: 404) == .missing)
        #expect(LibraryRefreshPolicy.answer(forStatus: 410) == .missing)
        for code in [400, 403, 429, 500, 502, 503] {
            #expect(LibraryRefreshPolicy.answer(forStatus: code) == .failed)
        }
    }

    @Test func dueAfterFifteenMinutes() {
        #expect(LibraryRefreshPolicy.isDue(enabled: true, lastRefresh: nil, now: now))
        #expect(!LibraryRefreshPolicy.isDue(enabled: true, lastRefresh: now.addingTimeInterval(-60), now: now))
        #expect(!LibraryRefreshPolicy.isDue(enabled: true, lastRefresh: now.addingTimeInterval(-(15 * 60 - 1)), now: now))
        #expect(LibraryRefreshPolicy.isDue(enabled: true, lastRefresh: now.addingTimeInterval(-15 * 60), now: now))
        // The clock moved back past the last refresh.
        #expect(LibraryRefreshPolicy.isDue(enabled: true, lastRefresh: now.addingTimeInterval(3600), now: now))
    }

    @Test func neverDueWhenSwitchedOff() {
        #expect(!LibraryRefreshPolicy.isDue(enabled: false, lastRefresh: nil, now: now))
        #expect(!LibraryRefreshPolicy.isDue(enabled: false, lastRefresh: now.addingTimeInterval(-86400), now: now))
    }

    @Test func theRingFillsWithThePullAndStopsFull() {
        #expect(LibraryRefreshPolicy.pullProgress(0) == 0)
        #expect(LibraryRefreshPolicy.pullProgress(-30) == 0)
        #expect(LibraryRefreshPolicy.pullProgress(.nan) == 0)
        #expect(LibraryRefreshPolicy.pullProgress(LibraryRefreshPolicy.pullThreshold / 2) == 0.5)
        #expect(LibraryRefreshPolicy.pullProgress(LibraryRefreshPolicy.pullThreshold) == 1)
        #expect(LibraryRefreshPolicy.pullProgress(LibraryRefreshPolicy.pullThreshold * 3) == 1)
    }

    @Test func theDoneLineSaysWhatTheCheckFound() {
        #expect(LibraryRefreshPolicy.doneLine(newChapters: 0) == "Library refreshed")
        #expect(LibraryRefreshPolicy.doneLine(newChapters: nil) == "Library refreshed")
        #expect(LibraryRefreshPolicy.doneLine(newChapters: 1) == "1 new chapter")
        #expect(LibraryRefreshPolicy.doneLine(newChapters: 12) == "12 new chapters")
    }

    @Test func theCountGoesFromTheFirstSeriesToTheLast() {
        var count = LibraryRefreshCount(total: 3)
        #expect(LibraryRefreshPolicy.progressLine(count) == "Updating 1 of 3 series")
        #expect(count.fraction == 0)
        count.advance()
        #expect(LibraryRefreshPolicy.progressLine(count) == "Updating 2 of 3 series")
        count.advance(by: 2)
        #expect(LibraryRefreshPolicy.progressLine(count) == "Updating 3 of 3 series")
        #expect(count.fraction == 1)
    }

    @Test func theCountNeverRunsPastItsTotal() {
        var count = LibraryRefreshCount(total: 2)
        count.advance(by: 5)
        #expect(count.done == 2)
        count.advance(by: -3)
        #expect(count.done == 2)
        #expect(LibraryRefreshCount(total: 2, done: 9).done == 2)
        #expect(LibraryRefreshCount(total: -1).total == 0)
        #expect(LibraryRefreshCount().fraction == 0)
    }

    @Test func theCountIsCompleteOnceEverySeriesAnswered() {
        var count = LibraryRefreshCount(total: 2)
        #expect(!count.isComplete)
        count.advance()
        #expect(!count.isComplete)
        count.advance()
        #expect(count.isComplete)
        #expect(LibraryRefreshCount().isComplete)
    }
}

