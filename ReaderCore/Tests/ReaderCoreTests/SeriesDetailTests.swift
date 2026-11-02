import Foundation
import Testing
@testable import ReaderCore

@Suite struct SeriesDetailTests {
    private func state(_ id: String, _ read: SeriesReadState) -> SeriesChapterState {
        SeriesChapterState(id: id, read: read)
    }

    @Test func resumePicksTheLastInProgressChapter() {
        let chapters = [
            state("a", .inProgress),
            state("b", .unread),
            state("c", .inProgress),
            state("d", .read),
        ]
        let target = SeriesResume.target(in: chapters, readAgain: false)
        #expect(target == SeriesResumeTarget(id: "c", verb: .resume))
        #expect(target?.title(.komga) == "Resume")
        #expect(target?.title(.streaming) == "Continue")
    }

    @Test func resumeStartsAtTheFirstUnreadChapter() {
        let chapters = [state("a", .read), state("b", .unread), state("c", .unread)]
        let target = SeriesResume.target(in: chapters, readAgain: false)
        #expect(target == SeriesResumeTarget(id: "b", verb: .start))
        #expect(target?.title(.komga) == "Start")
        #expect(target?.title(.local) == "Read")
    }

    @Test func finishedServerSeriesHidesTheButtonAndALocalFileOffersItAgain() {
        let chapters = [state("only", .read)]
        #expect(SeriesResume.target(in: chapters, readAgain: false) == nil)
        #expect(SeriesResume.target(in: chapters, readAgain: true) == SeriesResumeTarget(id: "only", verb: .readAgain))
        #expect(SeriesResume.target(in: chapters, readAgain: true)?.title(.local) == "Read again")
        #expect(SeriesResume.target(in: [SeriesChapterState](), readAgain: true) == nil)
    }

    @Test func komgaBooksResumeTheInProgressVolume() throws {
        let json = Data("""
        {"content":[
          {"id":"v1","name":"Fixture Volume 1","media":{"pagesCount":3}},
          {"id":"v2","name":"Fixture Volume 2","media":{"pagesCount":3},"readProgress":{"page":2,"completed":false}},
          {"id":"v3","name":"Other Volume 1","media":{"pagesCount":3},"readProgress":{"page":3,"completed":true}}
        ],"last":true}
        """.utf8)
        let books = try JSONDecoder().decode(KomgaPage<KomgaBook>.self, from: json).content
        #expect(books.map(\.seriesReadState) == [.unread, .inProgress, .read])
        let target = SeriesResume.target(
            in: books, storedNewestFirst: SeriesDetailCapabilities.komga.storedNewestFirst,
            readAgain: SeriesDetailCapabilities.komga.readAgainWhenFinished
        )
        #expect(target == SeriesResumeTarget(id: "v2", verb: .resume))
        #expect(target?.title(.komga) == "Resume")
    }

    @Test func externalStartOpensTheOldestChapterWhenTheSourceListsNewestFirst() {
        let stored = [UnreadSeriesChapter(chapterID: "2"), UnreadSeriesChapter(chapterID: "1")]
        let target = SeriesResume.target(
            in: stored, storedNewestFirst: SeriesDetailCapabilities.external.storedNewestFirst,
            readAgain: SeriesDetailCapabilities.external.readAgainWhenFinished
        )
        #expect(target == SeriesResumeTarget(id: "1", verb: .start))
        #expect(SeriesChapterOrder.displayed(stored, storedNewestFirst: true, showNewestFirst: true).map(\.chapterID) == ["2", "1"])
        #expect(SeriesChapterOrder.displayed(stored, storedNewestFirst: true, showNewestFirst: false).map(\.chapterID) == ["1", "2"])
    }

    @Test func kavitaContinuesTheChapterThatWasLastRead() {
        let chapters = [
            TitledSeriesChapter(id: "a", title: "Chapter 1", lastReadTitle: "Chapter 2"),
            TitledSeriesChapter(id: "b", title: "Chapter 2", lastReadTitle: "Chapter 2"),
            TitledSeriesChapter(id: "c", title: "Chapter 3", lastReadTitle: nil),
        ]
        #expect(chapters.map(\.seriesReadState) == [.unread, .inProgress, .unread])
        let target = SeriesResume.target(in: Array(chapters.prefix(2)), storedNewestFirst: false, readAgain: false)
        #expect(target == SeriesResumeTarget(id: "b", verb: .resume))
        let fresh = [
            TitledSeriesChapter(id: "a", title: "Fixture Chapter", lastReadTitle: nil),
        ]
        #expect(SeriesResume.target(in: fresh, storedNewestFirst: false, readAgain: false)?.verb == .start)
    }

    @Test func localProgressIsTheChapterNotThePage() {
        let unread = LocalSeriesChapter(id: "c", progress: .unread)
        let reading = LocalSeriesChapter(id: "c", progress: ReadingProgress.make(lastPage: 3, pageCount: 8, hasBeenRead: true))
        let finished = LocalSeriesChapter(id: "c", progress: ReadingProgress.make(lastPage: 7, pageCount: 8, hasBeenRead: true))
        #expect(unread.seriesReadState == .unread)
        #expect(reading.seriesReadState == .inProgress)
        #expect(finished.seriesReadState == .read)
        #expect(reading.seriesReadState.label == "Reading")
        #expect(SeriesResume.target(in: [reading], storedNewestFirst: false, readAgain: true)?.title(.local) == "Continue")
        #expect(SeriesResume.target(in: [finished], storedNewestFirst: false, readAgain: true)?.title(.local) == "Read again")
        #expect(SeriesResume.target(in: [unread], storedNewestFirst: false, readAgain: true)?.title(.local) == "Read")
    }

    @Test func capabilitiesHideWhatASourceCannotDo() {
        #expect(SeriesDetailCapabilities.local.library == false)
        #expect(SeriesDetailCapabilities.local.downloads == false)
        #expect(SeriesDetailCapabilities.local.tracking == true)
        #expect(SeriesDetailCapabilities.local.readAgainWhenFinished == true)
        #expect(SeriesDetailCapabilities.komga.downloads == true)
        #expect(SeriesDetailCapabilities.komga.share == true)
        #expect(SeriesDetailCapabilities.komga.storedNewestFirst == false)
        #expect(SeriesDetailCapabilities.kavita.share == false)
        #expect(SeriesDetailCapabilities.kavita.tracking == false)
        #expect(SeriesDetailCapabilities.external.storedNewestFirst == true)
        #expect(SeriesDetailCapabilities.external.tracking == false)
        #expect(SeriesDetailCapabilities.external.libraryLongPress == true)
    }

    @Test func downloadOfferHidesAControlThatCannotFetch() {
        #expect(SeriesDownloadOffer.offer(sourceDownloads: false, canFetch: true, status: .notDownloaded) == .hidden)
        #expect(SeriesDownloadOffer.offer(sourceDownloads: true, canFetch: true, status: .notDownloaded) == .ready)
        #expect(SeriesDownloadOffer.offer(sourceDownloads: true, canFetch: true, status: .inProgress) == .busy)
        #expect(SeriesDownloadOffer.offer(sourceDownloads: true, canFetch: true, status: .downloaded) == .done)
        #expect(SeriesDownloadOffer.offer(sourceDownloads: true, canFetch: false, status: .notDownloaded) == .hidden)
        #expect(SeriesDownloadOffer.offer(sourceDownloads: true, canFetch: false, status: .downloaded) == .done)
    }

    @Test func copyMatchesTheExistingSeriesPage() {
        #expect(SeriesDetailCopy.heading(count: 0) == "0 chapters")
        #expect(SeriesDetailCopy.heading(count: 1) == "1 chapter")
        #expect(SeriesDetailCopy.heading(count: 248) == "248 chapters")
        #expect(SeriesDetailCopy.sortFilterValue(newestFirst: true, downloadedOnly: true) == "Newest first, Downloaded")
        #expect(SeriesDetailCopy.sortFilterValue(newestFirst: nil, downloadedOnly: false) == "")
        #expect(SeriesDetailCopy.pageText(page: 14, of: 22) == "Page 14 of 22")
        #expect(SeriesDetailCopy.pageText(page: 3, of: 0) == "Page 3")
        #expect(SeriesDetailCopy.sortValue(newestFirst: true) == "Newest first")
        #expect(SeriesDetailCopy.sortValue(newestFirst: false) == "Oldest first")
        #expect(SeriesDetailCopy.libraryHint(inLibrary: false) == "Saves the series without downloading it")
        #expect(SeriesDetailCopy.libraryHint(inLibrary: true) == "Removes the series from your Library")
    }

    @Test func komgaSortKeepsTheServerOrderUntilNewestIsAskedFor() {
        let ids = ["v1", "v2"]
        #expect(SeriesChapterOrder.displayed(ids, storedNewestFirst: false, showNewestFirst: false) == ["v1", "v2"])
        #expect(SeriesChapterOrder.displayed(ids, storedNewestFirst: false, showNewestFirst: true) == ["v2", "v1"])
    }

    @Test func continueLabelNamesTheChapterItOpens() {
        #expect(SeriesContinueLabel.text(verb: .start, chapterTitle: "Chapter 1") == "Start reading")
        #expect(SeriesContinueLabel.text(verb: .readAgain, chapterTitle: "Chapter 248") == "Read again")
        #expect(SeriesContinueLabel.text(verb: .resume, chapterTitle: "Chapter 112") == "Continue Ch. 112")
        #expect(SeriesContinueLabel.text(verb: .resume, chapterTitle: "Ch.112 - The Fall") == "Continue Ch. 112")
        #expect(SeriesContinueLabel.text(verb: .resume, chapterTitle: "Chapter 12.5: Extra") == "Continue Ch. 12.5")
        #expect(SeriesContinueLabel.text(verb: .resume, chapterTitle: "Fixture Volume 2") == "Continue Vol. 2")
        #expect(SeriesContinueLabel.text(verb: .resume, chapterTitle: "Fixture Chapter One") == "Continue")
        #expect(SeriesContinueLabel.text(verb: .resume, chapterTitle: nil) == "Continue")
        #expect(SeriesContinueLabel.shortTitle("2nd Impact") == nil)
    }

    @Test func downloadMenuPicksNextUnreadOrAllMissingChapters() {
        func chapter(_ id: String, _ read: SeriesReadState, downloaded: Bool = false) -> SeriesDownloadCandidate {
            SeriesDownloadCandidate(id: id, read: read, downloaded: downloaded)
        }
        let chapters = [
            chapter("1", .read, downloaded: true),
            chapter("2", .read),
            chapter("3", .inProgress),
            chapter("4", .unread, downloaded: true),
            chapter("5", .unread),
            chapter("6", .unread),
            chapter("7", .unread),
            chapter("8", .unread),
            chapter("9", .unread),
            chapter("10", .unread),
        ]
        #expect(SeriesDownloadPick.ids(.nextOne, in: chapters) == ["3"])
        #expect(SeriesDownloadPick.ids(.nextFive, in: chapters) == ["3", "5", "6", "7", "8"])
        #expect(SeriesDownloadPick.ids(.nextTen, in: chapters) == ["3", "5", "6", "7", "8", "9", "10"])
        #expect(SeriesDownloadPick.ids(.unread, in: chapters) == ["3", "5", "6", "7", "8", "9", "10"])
        #expect(SeriesDownloadPick.ids(.all, in: chapters) == ["2", "3", "5", "6", "7", "8", "9", "10"])
        #expect(SeriesDownloadPick.ids(.nextFive, in: [chapter("1", .read), chapter("2", .read)]) == [])
        #expect(SeriesDownloadPick.ids(.nextFive, in: [chapter("1", .unread), chapter("2", .unread)]) == ["1", "2"])
        #expect(SeriesDownloadScope.allCases.map(\.title) == [
            "Next chapter", "Next 5 chapters", "Next 10 chapters", "All unread chapters", "All chapters",
        ])
    }

    /// Next skips chapters already on the device: with 1 to 3 downloaded, Next 5 is 4 to 8, not 1 to 5.
    @Test func nextSkipsPastChaptersAlreadyDownloaded() {
        func chapters(readThrough last: Int, downloaded: ClosedRange<Int>) -> [SeriesDownloadCandidate] {
            (1...12).map { number in
                SeriesDownloadCandidate(id: "\(number)", read: number <= last ? .read : .unread, downloaded: downloaded.contains(number))
            }
        }
        let fresh = chapters(readThrough: 0, downloaded: 1...3)
        #expect(SeriesDownloadPick.ids(.nextOne, in: fresh) == ["4"])
        #expect(SeriesDownloadPick.ids(.nextFive, in: fresh) == ["4", "5", "6", "7", "8"])
        #expect(SeriesDownloadPick.ids(.nextTen, in: fresh) == ["4", "5", "6", "7", "8", "9", "10", "11", "12"])
        let freshRows = SeriesDownloadPick.availability(in: fresh)
        #expect(freshRows[.nextOne] == .ready(1))
        #expect(freshRows[.nextFive] == .ready(5))
        #expect(freshRows[.nextTen] == .ready(9))

        // Reading position still counts: chapters 1 and 2 are read, so Next starts at 3 and reaches past 3 to 7.
        let reading = chapters(readThrough: 2, downloaded: 3...7)
        #expect(SeriesDownloadPick.ids(.nextOne, in: reading) == ["8"])
        #expect(SeriesDownloadPick.ids(.nextFive, in: reading) == ["8", "9", "10", "11", "12"])
        let rows = SeriesDownloadPick.availability(in: reading)
        #expect(rows[.nextOne] == .ready(1))
        #expect(rows[.nextFive] == .ready(5))
        #expect(rows[.nextTen] == .ready(5))
        #expect(rows[.unread] == .ready(5))
        #expect(rows[.all] == .ready(7))
    }

    /// The case from the screenshot: the last chapter is in progress and on the device, older ones are not.
    @Test func rowsSayDownloadedInsteadOfGoingBlank() {
        let chapters = [
            SeriesDownloadCandidate(id: "221", read: .read, status: .notDownloaded),
            SeriesDownloadCandidate(id: "222", read: .read, status: .downloaded),
            SeriesDownloadCandidate(id: "223", read: .inProgress, status: .downloaded),
        ]
        let rows = SeriesDownloadPick.availability(in: chapters)
        #expect(rows[.nextOne] == .downloaded)
        #expect(rows[.nextFive] == .downloaded)
        #expect(rows[.unread] == .downloaded)
        #expect(rows[.all] == .ready(1))
        #expect(SeriesDownloadPick.ids(.nextFive, in: chapters) == [])
    }

    @Test func rowsTellQueuedFromDownloadedAndAllRead() {
        let queued = [
            SeriesDownloadCandidate(id: "1", read: .read, status: .downloaded),
            SeriesDownloadCandidate(id: "2", read: .unread, status: .downloaded),
            SeriesDownloadCandidate(id: "3", read: .unread, status: .inProgress),
        ]
        let rows = SeriesDownloadPick.availability(in: queued)
        #expect(rows[.nextOne] == .queued, "nothing left to add, and chapter 3 is still coming")
        #expect(rows[.nextFive] == .queued)
        #expect(rows[.unread] == .queued)
        #expect(rows[.all] == .queued)

        let finished = [
            SeriesDownloadCandidate(id: "1", read: .read, status: .notDownloaded),
            SeriesDownloadCandidate(id: "2", read: .read, status: .downloaded),
        ]
        let done = SeriesDownloadPick.availability(in: finished)
        #expect(done[.nextOne] == .allRead)
        #expect(done[.unread] == .allRead)
        #expect(done[.all] == .ready(1))

        #expect(SeriesDownloadPick.availability(in: [])[.nextFive] == .empty)
        #expect(SeriesDownloadAvailability.ready(3).count == 3)
        #expect(SeriesDownloadAvailability.downloaded.count == 0)
    }

    @Test func tallyMatchesPickCounts() {
        let reads: [SeriesReadState] = [.read, .read, .inProgress, .unread, .unread, .unread, .unread, .unread, .unread]
        let statuses: [ChapterDownloadStatus] = [.notDownloaded, .downloaded, .notDownloaded, .inProgress, .notDownloaded,
                                                 .downloaded, .notDownloaded, .notDownloaded, .notDownloaded]
        let chapters = zip(reads, statuses).enumerated().map { index, pair in
            SeriesDownloadCandidate(id: "\(index)", read: pair.0, status: pair.1)
        }
        let rows = SeriesDownloadPick.availability(in: chapters)
        for scope in SeriesDownloadScope.allCases {
            #expect(rows[scope]?.count == SeriesDownloadPick.ids(scope, in: chapters).count, "\(scope)")
        }
    }

    @Test func markPreviousSkipsChaptersAlreadyRead() {
        let chapters = [state("a", .read), state("b", .unread), state("c", .inProgress), state("d", .unread), state("e", .unread)]
        #expect(SeriesMarkRead.previous(of: "d", in: chapters) == ["b", "c"])
        #expect(SeriesMarkRead.previous(of: "a", in: chapters) == [])
        #expect(SeriesMarkRead.previous(of: "missing", in: chapters) == [])
    }

    @Test func lastReadStartsAtTheFirstChapterWhenNothingWasRead() {
        let ids = ["u1", "u2", "u3"], titles = ["Ch 1", "Ch 2", "Ch 3"]
        #expect(LastReadResume.target(ids: ids, titles: titles, last: nil) == SeriesResumeTarget(id: "u1", verb: .start))
        #expect(LastReadResume.target(ids: [], titles: [], last: nil) == nil)
    }

    @Test func lastReadResumesTheChapterInProgress() {
        let ids = ["u1", "u2", "u3"], titles = ["Ch 1", "Ch 2", "Ch 3"]
        let last = LastReadChapter(title: "Ch 2", position: 2, finished: false)
        #expect(LastReadResume.target(ids: ids, titles: titles, last: last) == SeriesResumeTarget(id: "u2", verb: .resume))
    }

    @Test func lastReadMovesOnOnceTheChapterIsFinished() {
        let ids = ["u1", "u2", "u3"], titles = ["Ch 1", "Ch 2", "Ch 3"]
        let last = LastReadChapter(title: "Ch 2", position: 2, finished: true)
        #expect(LastReadResume.target(ids: ids, titles: titles, last: last) == SeriesResumeTarget(id: "u3", verb: .resume))
        let end = LastReadChapter(title: "Ch 3", position: 3, finished: true)
        #expect(LastReadResume.target(ids: ids, titles: titles, last: end) == nil)
    }

    @Test func lastReadFindsTheChapterByTitleBeforePosition() {
        // A new chapter was added at the start of reading order, so the saved position is stale.
        let ids = ["u0", "u1", "u2"], titles = ["Ch 0", "Ch 1", "Ch 2"]
        let last = LastReadChapter(title: "Ch 1", position: 1, finished: false)
        #expect(LastReadResume.target(ids: ids, titles: titles, last: last)?.id == "u1")
        // A renamed chapter falls back to the position.
        let renamed = LastReadChapter(title: "Chapter One", position: 2, finished: false)
        #expect(LastReadResume.target(ids: ids, titles: titles, last: renamed)?.id == "u1")
        let lost = LastReadChapter(title: "Gone", position: 9, finished: false)
        #expect(LastReadResume.target(ids: ids, titles: titles, last: lost) == SeriesResumeTarget(id: "u0", verb: .start))
    }

    /// Chapters read on their own are skipped: once the chapter read last is finished, Continue opens the next one that
    /// is not read, and Start skips chapters marked read before anything was opened.
    @Test func lastReadSkipsChaptersAlreadyRead() {
        let ids = ["u1", "u2", "u3", "u4"], titles = ["Ch 1", "Ch 2", "Ch 3", "Ch 4"]
        let read: Set<String> = ["u1", "u3"]
        let finished = LastReadChapter(title: "Ch 2", position: 2, finished: true)
        #expect(LastReadResume.target(ids: ids, titles: titles, last: finished, isRead: read.contains)
            == SeriesResumeTarget(id: "u4", verb: .resume))
        // The chapter read last is resumed even when it was read before.
        let rereading = LastReadChapter(title: "Ch 3", position: 3, finished: false)
        #expect(LastReadResume.target(ids: ids, titles: titles, last: rereading, isRead: read.contains)
            == SeriesResumeTarget(id: "u3", verb: .resume))
        #expect(LastReadResume.target(ids: ids, titles: titles, last: nil, isRead: read.contains)
            == SeriesResumeTarget(id: "u2", verb: .start))
        // Nothing left to open.
        let caughtUp = LastReadChapter(title: "Ch 3", position: 3, finished: true)
        #expect(LastReadResume.target(ids: ids, titles: titles, last: caughtUp, isRead: { $0 != "u2" }) == nil)
        #expect(LastReadResume.target(ids: ids, titles: titles, last: nil, isRead: { _ in true }) == nil)
    }

    /// The extension page counts Next from the chapter Continue opens, which follows the chapter read last, not the read
    /// states: with only chapter 877 finished, Next starts at 878, not at chapter 1.
    @Test func nextCountsFromTheGivenResumeChapter() {
        let chapters = (1...6).map { number in
            SeriesDownloadCandidate(id: "\(number)", read: number == 3 ? .read : .unread, downloaded: number == 5)
        }
        #expect(SeriesDownloadPick.ids(.nextOne, in: chapters, resumeID: "4") == ["4"])
        #expect(SeriesDownloadPick.ids(.nextFive, in: chapters, resumeID: "4") == ["4", "6"])
        #expect(SeriesDownloadPick.ids(.unread, in: chapters, resumeID: "4") == ["1", "2", "4", "6"])
        let rows = SeriesDownloadPick.availability(in: chapters, resumeID: "4")
        #expect(rows[.nextOne] == .ready(1))
        #expect(rows[.nextFive] == .ready(2))
        #expect(rows[.unread] == .ready(4))
        #expect(rows[.all] == .ready(5))

        // Caught up: the last chapter is finished, so Next has nothing even though earlier chapters are unread.
        #expect(SeriesDownloadPick.ids(.nextFive, in: chapters, resumeID: nil) == [])
        let caughtUp = SeriesDownloadPick.availability(in: chapters, resumeID: nil)
        #expect(caughtUp[.nextOne] == .allRead)
        #expect(caughtUp[.unread] == .ready(4))
        // An id that is not listed counts the same as none.
        #expect(SeriesDownloadPick.ids(.nextOne, in: chapters, resumeID: "missing") == [])
    }
}
