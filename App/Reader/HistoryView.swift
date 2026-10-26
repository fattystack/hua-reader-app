import ReaderCore
import SwiftData
import SwiftUI

struct HistoryView: View {
    @Query(sort: \ComicRecord.addedAt, order: .reverse) private var comics: [ComicRecord]
    @Environment(\.modelContext) private var modelContext
    @State private var openID: UUID?
    @State private var confirmClear = false

    private var recent: [ComicRecord] {
        let visible = comics.filter { comic in
            guard let hidden = comic.hiddenFromHistoryAt else { return true }
            return (comic.lastReadAt ?? .distantPast) > hidden
        }
        let byID = Dictionary(uniqueKeysWithValues: visible.map { ($0.id.uuidString, $0) })
        return LibraryOrganizer.recentlyRead(visible.map { $0.libraryItem() }).compactMap { byID[$0.id] }
    }

    /// Everything after the Continue Reading card, grouped by day.
    private func groups(_ recent: [ComicRecord]) -> [(day: Date, comics: [ComicRecord])] {
        let byID = Dictionary(uniqueKeysWithValues: recent.map { ($0.id.uuidString, $0) })
        return LibraryOrganizer.groupedByDay(recent.dropFirst().map { $0.libraryItem() }).map { group in
            (group.day, group.items.compactMap { byID[$0.id] })
        }
    }

    private func title(for day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Earlier Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month().day())
    }

    var body: some View {
        let recent = recent
        NavigationStack {
            Group {
                if let latest = recent.first {
                    List {
                        Section {
                            ContinueCard(comic: latest) { openID = latest.id }
                        }
                        ForEach(groups(recent), id: \.day) { group in
                            Section(title(for: group.day)) {
                                ForEach(group.comics) { comic in
                                    Button {
                                        openID = comic.id
                                    } label: {
                                        HistoryRow(comic: comic)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(comic.title), \(comic.pageSummary)")
                                    .accessibilityHint("Resumes reading")
                                    .swipeActions {
                                        Button("Remove", role: .destructive) {
                                            comic.hiddenFromHistoryAt = .now
                                            try? modelContext.save()
                                        }
                                    }
                                }
                            }
                        }
                    }
                } else {
                    ContentUnavailableView {
                        Label("No reading history", systemImage: "clock")
                    } description: {
                        Text("Comics you open will show up here so you can resume.")
                    }
                }
            }
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                if !recent.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { confirmClear = true } label: { Image(systemName: "trash") }
                            .accessibilityLabel("Clear")
                    }
                }
            }
            .confirmationDialog("Clear reading history?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear History", role: .destructive) {
                    for comic in comics { comic.hiddenFromHistoryAt = .now }
                    try? modelContext.save()
                }
            } message: {
                Text("Comics stay in your library.")
            }
            .modifier(ReaderCover(comicID: $openID))
        }
    }
}

private extension ComicRecord {
    var pageSummary: String {
        progress == .finished ? "Finished" : "Page \(lastPage + 1) of \(pageCount)"
    }
}

private struct ContinueCard: View {
    let comic: ComicRecord
    let resume: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Continue Reading")
                .font(.headline)
            HStack(spacing: 16) {
                FileImage(url: LibraryFiles.pageURL(id: comic.id, file: comic.coverFileName), maxPixel: 480)
                    .frame(width: 96, height: 144)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
                VStack(alignment: .leading, spacing: 8) {
                    Text(comic.title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(3)
                    Text(comic.pageSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let fraction = comic.progress.fraction {
                        ProgressView(value: fraction).tint(Theme.indigo)
                    }
                }
            }
            Button(action: resume) {
                Label("Resume", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityLabel("Resume \(comic.title)")
        }
        .padding(.vertical, 6)
    }
}

private struct HistoryRow: View {
    let comic: ComicRecord

    var body: some View {
        HStack(spacing: 12) {
            FileImage(url: LibraryFiles.pageURL(id: comic.id, file: comic.coverFileName), maxPixel: 240)
                .frame(width: 48, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(comic.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text(comic.pageSummary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let fraction = comic.progress.fraction {
                    ProgressView(value: fraction).tint(Theme.indigo)
                }
            }
        }
    }
}
