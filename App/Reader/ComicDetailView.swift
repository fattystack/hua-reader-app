import ReaderCore
import SwiftUI

/// A file already in the library, shown on the shared series page. One file is one chapter.
/// Page position stays inside the reader; this page only says whether that chapter is unread, in progress, or read.
struct ComicDetailView: View {
    let comic: ComicRecord
    @Environment(Trackers.self) private var trackingController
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
        let title = target.title(.local)
        return SeriesResumeControl(title: title, accessibilityLabel: "\(title) \(comic.title)", identifier: "read-button") {
            reading = true
        }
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
                    label: AnyView(LocalChapterLabel(title: comic.title, state: chapter.seriesReadState)),
                    trailing: AnyView(EmptyView()),
                    open: { reading = true }
                ),
            ],
            heading: SeriesDetailCopy.heading(count: 1),
            showsChapters: true,
            sort: nil,
            resume: resume,
            library: nil,
            share: nil,
            tracking: SeriesDetailCapabilities.local.tracking
                ? SeriesTrackingControl(linked: trackingController.isLinked(series: series)) { tracking = true } : nil,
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
}

private struct LocalChapterLabel: View {
    let title: String
    let state: SeriesReadState

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                Text(state.label)
                    .font(.footnote)
                    .foregroundStyle(state == .inProgress ? Theme.accent : .secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
