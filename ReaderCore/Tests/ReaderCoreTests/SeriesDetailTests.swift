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
        #expect(SeriesDownloadPick.ids(.next, in: chapters) == ["3", "5", "6", "7", "8"])
        #expect(SeriesDownloadPick.ids(.unread, in: chapters) == ["3", "5", "6", "7", "8", "9", "10"])
        #expect(SeriesDownloadPick.ids(.all, in: chapters) == ["2", "3", "5", "6", "7", "8", "9", "10"])
        #expect(SeriesDownloadPick.ids(.next, in: [chapter("1", .read), chapter("2", .read)]) == [])
        #expect(SeriesDownloadPick.ids(.next, in: [chapter("1", .unread), chapter("2", .unread)]) == ["1", "2"])
        #expect(SeriesDownloadScope.next.title == "Next 5")
        #expect(SeriesDownloadScope.allCases.map(\.title) == ["Next 5", "Unread", "All"])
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
        #expect(LastReadResume.states(ids: ids, titles: titles, last: nil).map(\.read) == [.unread, .unread, .unread])
        #expect(LastReadResume.target(ids: [], titles: [], last: nil) == nil)
    }

    @Test func lastReadResumesTheChapterInProgress() {
        let ids = ["u1", "u2", "u3"], titles = ["Ch 1", "Ch 2", "Ch 3"]
        let last = LastReadChapter(title: "Ch 2", position: 2, finished: false)
        #expect(LastReadResume.target(ids: ids, titles: titles, last: last) == SeriesResumeTarget(id: "u2", verb: .resume))
        #expect(LastReadResume.states(ids: ids, titles: titles, last: last).map(\.read) == [.read, .inProgress, .unread])
    }

    @Test func lastReadMovesOnOnceTheChapterIsFinished() {
        let ids = ["u1", "u2", "u3"], titles = ["Ch 1", "Ch 2", "Ch 3"]
        let last = LastReadChapter(title: "Ch 2", position: 2, finished: true)
        #expect(LastReadResume.target(ids: ids, titles: titles, last: last) == SeriesResumeTarget(id: "u3", verb: .resume))
        #expect(LastReadResume.states(ids: ids, titles: titles, last: last).map(\.read) == [.read, .read, .unread])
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
}
