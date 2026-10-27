import SwiftData
import SwiftUI

/// Series-style screen for an imported comic: cover, progress and a Read button (same look as the Komga series screen).
struct ComicDetailView: View {
    let comic: ComicRecord
    @State private var reading = false
    @State private var tracking = false
    @Environment(TrackingController.self) private var trackingController

    private var series: String { comic.seriesName ?? comic.title }

    private var buttonTitle: String {
        switch comic.progress {
        case .unread: "Read"
        case .reading: "Continue"
        case .finished: "Read again"
        }
    }

    private var progressText: String {
        switch comic.progress {
        case .unread: "Not started"
        case .reading: "Page \(comic.lastPage + 1) of \(comic.pageCount)"
        case .finished: "Finished"
        }
    }

    var body: some View {
        ScrollView {
            HStack(alignment: .bottom, spacing: 16) {
                FileImage(url: LibraryFiles.pageURL(id: comic.id, file: comic.coverFileName), maxPixel: 720)
                    .frame(width: 112, height: 168)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(comic.title).font(.title2.bold())
                    Text("\(comic.pageCount) \(comic.pageCount == 1 ? "page" : "pages")")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(progressText)
                        .font(.subheadline)
                        .foregroundStyle(comic.progress == .unread || comic.progress == .finished ? Color.secondary : Color.accentColor)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 96)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
        .background(alignment: .top) {
            LinearGradient(colors: [Color.accentColor.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 360).ignoresSafeArea()
        }
        .overlay(alignment: .bottom) {
            Button { reading = true } label: {
                Label(buttonTitle, systemImage: "book.fill")
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 50)
                    .foregroundStyle(.white)
                    .background(Color.accentColor, in: Capsule())
                    .shadow(color: Color.accentColor.opacity(0.4), radius: 12, y: 6)
            }
            .padding(.bottom, 12)
            .accessibilityIdentifier("read-button")
            .accessibilityLabel("\(buttonTitle) \(comic.title)")
        }
        .navigationTitle(comic.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { tracking = true } label: { Image(systemName: "chart.line.uptrend.xyaxis") }
                    .accessibilityLabel("Tracking")
            }
        }
        .sheet(isPresented: $tracking) { TrackingSheet(series: series) }
        .fullScreenCover(isPresented: $reading) { ReaderView(comic: comic) }
    }
}
