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
            meta: comic.isNovel ? SeriesDetailCopy.heading(count: comic.pageCount).lowercased() : "\(comic.pageCount) \(comic.pageCount == 1 ? "page" : "pages")",
            about: SeriesAboutInfo(title: comic.title),
            chapters: [
                SeriesChapterItem(
                    id: chapter.chapterID,
                    title: comic.title,
                    read: chapter.seriesReadState,
                    progress: progress,
                    open: { reading = true },
                    markRead: chapter.seriesReadState == .read ? nil : markRead
                ),
            ],
            heading: SeriesDetailCopy.heading(count: 1),
            showsChapters: true,
            sort: nil,
            resume: resume,
            library: nil,
            tracking: SeriesDetailCapabilities.local.tracking
                ? SeriesTrackingControl(linked: trackingController.isLinked(series: series)) { tracking = true } : nil,
            download: nil,
            more: SeriesMoreMenu(migrateName: series, categories: SeriesCategoriesTarget(seriesName: series)),
            isLoading: false,
            isEmpty: false,
            cover: AnyView(FileImage(url: LibraryFiles.pageURL(id: comic.id, file: comic.coverFileName), maxPixel: 720)),
            zoom: zoom
        )
        .navigationTitle(comic.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $tracking) { TrackingSheet(series: series, novel: comic.isNovel) }
        .fullScreenCover(isPresented: $reading) { LibraryReaderView(comic: comic).readerZoom(in: zoom) }
    }

    /// The last page is the saved position, which is what finishing the file in the reader leaves behind.
    private func markRead() {
        comic.lastPage = max(0, comic.pageCount - 1)
        comic.lastReadAt = .now
        try? modelContext.save()
    }
}
