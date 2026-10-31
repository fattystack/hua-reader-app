import ReaderCore
import SwiftUI

/// A file already in the library, shown on the shared series page. One file is one chapter.
/// Page position stays inside the reader; this page only says whether that chapter is unread, in progress, or read.
struct ComicDetailView: View {
    let comic: ComicRecord
    @Environment(Trackers.self) private var trackingController
    @Environment(\.modelContext) private var modelContext
    @State private var reading = false
    @State private var tracking = false
    @Namespace private var zoom

    private var series: String { comic.seriesName ?? comic.title }

    private var chapter: LocalSeriesChapter { LocalSeriesChapter(id: comic.id.uuidString, progress: comic.progress) }

    private var resume: SeriesResumeControl? {
        guard let target = SeriesResume.target(
            in: [chapter], storedNewestFirst: SeriesDetailCapabilities.local.storedNewestFirst,
            readAgain: SeriesDetailCapabilities.local.readAgainWhenFinished
        ) else { return nil }
        let title = SeriesContinueLabel.text(verb: target.verb, chapterTitle: comic.title)
        return SeriesResumeControl(title: title, accessibilityLabel: "\(title) \(comic.title)", identifier: "read-button") {
            reading = true
        }
    }

    /// "8 pages", or "3 chapters" for a novel. Kept out of `body`, whose one long expression the type checker gave up on.
    private var meta: String {
        if comic.isNovel { return SeriesDetailCopy.heading(count: comic.pageCount).lowercased() }
        return "\(comic.pageCount) \(comic.pageCount == 1 ? "page" : "pages")"
    }

    private var trackingControl: SeriesTrackingControl? {
        guard SeriesDetailCapabilities.local.tracking else { return nil }
        return SeriesTrackingControl(linked: trackingController.isLinked(series: series)) { tracking = true }
    }

    private var chapterItem: SeriesChapterItem {
        let state = chapter.seriesReadState
        // A closure, not the method itself: handing the main-actor method over as a value is what the type checker choked on.
        let mark: (() -> Void)? = state == .read ? nil : { markRead() }
        return SeriesChapterItem(
            id: chapter.chapterID,
            title: comic.title,
            read: state,
            progress: progress,
            open: { reading = true },
            markRead: mark
        )
    }

    private var moreMenu: SeriesMoreMenu {
        SeriesMoreMenu(migrateName: series, categories: SeriesCategoriesTarget(seriesName: series))
    }

    /// "Page 3 of 8" while the file is part-way through.
    private var progress: String? {
        guard chapter.seriesReadState == .inProgress else { return nil }
        if comic.isNovel { return "Chapter \(comic.lastPage + 1) of \(comic.pageCount)" }
        return SeriesDetailCopy.pageText(page: comic.lastPage + 1, of: comic.pageCount)
    }

    var body: some View {
        SeriesDetailView(
            title: comic.title,
            author: nil,
            meta: meta,
            about: SeriesAboutInfo(title: comic.title),
            chapters: [chapterItem],
            heading: SeriesDetailCopy.heading(count: 1),
            showsChapters: true,
            sort: nil,
            resume: resume,
            library: nil,
            tracking: trackingControl,
            download: nil,
            more: moreMenu,
            isLoading: false,
            isEmpty: false,
            cover: AnyView(FileImage(url: LibraryFiles.pageURL(id: comic.id, file: comic.coverFileName), maxPixel: 720)),
            zoom: zoom
        )
        .navigationTitle(comic.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $tracking) { TrackingSheet(series: series, novel: comic.isNovel) }
        .fullScreenCover(isPresented: $reading) {
            // No zoom for novels: on iOS 18 the zoom transition closes the cover on a sideways swipe, which a
            // novel's page turns would set off.
            if comic.isNovel {
                LibraryReaderView(comic: comic)
            } else {
                LibraryReaderView(comic: comic).readerZoom(in: zoom)
            }
        }
    }

    /// The last page is the saved position, which is what finishing the file in the reader leaves behind.
    private func markRead() {
        comic.lastPage = max(0, comic.pageCount - 1)
        comic.lastReadAt = .now
        try? modelContext.save()
    }
}
