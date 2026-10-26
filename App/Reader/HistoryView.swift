import ReaderCore
import SwiftData
import SwiftUI

struct HistoryView: View {
    @Query(sort: \ComicRecord.addedAt, order: .reverse) private var comics: [ComicRecord]
    @State private var openID: UUID?

    private var recent: [ComicRecord] {
        let byID = Dictionary(uniqueKeysWithValues: comics.map { ($0.id.uuidString, $0) })
        return LibraryOrganizer.recentlyRead(comics.map { $0.libraryItem() }).compactMap { byID[$0.id] }
    }

    var body: some View {
        NavigationStack {
            Group {
                if recent.isEmpty {
                    ContentUnavailableView {
                        Label("No reading history", systemImage: "clock")
                    } description: {
                        Text("Comics you open will show up here so you can resume.")
                    }
                } else {
                    List(recent) { comic in
                        Button {
                            openID = comic.id
                        } label: {
                            HistoryRow(comic: comic)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(comic.title), page \(comic.lastPage + 1) of \(comic.pageCount)")
                        .accessibilityHint("Resumes reading")
                    }
                }
            }
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.large)
            .modifier(ReaderCover(comicID: $openID))
        }
    }
}

private struct HistoryRow: View {
    let comic: ComicRecord

    var body: some View {
        HStack(spacing: 12) {
            FileImage(url: LibraryFiles.pageURL(id: comic.id, file: comic.coverFileName), maxPixel: 240)
                .frame(width: 44, height: 66)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(comic.title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var subtitle: String {
        let when = comic.lastReadAt?.formatted(.relative(presentation: .named)) ?? ""
        return "Page \(comic.lastPage + 1) of \(comic.pageCount) · \(when)"
    }
}
