import ReaderCore
import SwiftData
import SwiftUI

struct HistoryView: View {
    @Query(sort: \ComicRecord.addedAt, order: .reverse) private var comics: [ComicRecord]
    @Query private var savedSeries: [SavedSeries]
    @Environment(\.modelContext) private var modelContext
    @State private var openID: UUID?
    @State private var confirmClear = false

    /// A local comic or a streamed series, merged into one list.
    private struct Entry: Identifiable {
        let item: ReaderCore.LibraryItem
        var comic: ComicRecord?
        var series: SavedSeries?
        var id: String { item.id }
    }

    private var recent: [Entry] {
        let visible = comics.filter { comic in
            guard let hidden = comic.hiddenFromHistoryAt else { return true }
            return (comic.lastReadAt ?? .distantPast) > hidden
        }
        let streamed = savedSeries.filter { series in
            guard let read = series.lastReadAt else { return false }
            return read > (series.hiddenFromHistoryAt ?? .distantPast)
        }
        var byID: [String: Entry] = [:]
        for comic in visible { byID[comic.id.uuidString] = Entry(item: comic.libraryItem(), comic: comic) }
        for series in streamed {
            let id = "series:\(series.serverID?.uuidString ?? ""):\(series.seriesID)"
            let item = ReaderCore.LibraryItem(id: id, title: series.title, addedAt: series.addedAt, lastReadAt: series.lastReadAt, categoryID: nil)
            byID[id] = Entry(item: item, series: series)
        }
        return LibraryOrganizer.recentlyRead(byID.values.map(\.item)).compactMap { byID[$0.id] }
    }

    /// Everything after the Continue Reading card, grouped by day.
    private func groups(_ rest: [Entry]) -> [(day: Date, entries: [Entry])] {
        let byID = Dictionary(rest.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return LibraryOrganizer.groupedByDay(rest.map(\.item)).map { group in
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
                    // The card resumes a local comic; a streamed series has no pages here, so it stays a row.
                    let card = latest.comic
                    List {
                        if let card {
                            Section {
                                ContinueCard(comic: card) { openID = card.id }
                            }
                        }
                        ForEach(groups(card == nil ? recent : Array(recent.dropFirst())), id: \.day) { group in
                            Section(title(for: group.day)) {
                                ForEach(group.entries) { entry in
                                    if let comic = entry.comic {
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
                                    } else if let series = entry.series {
                                        SavedSeriesRow(series: series, subtitle: series.historyText)
                                            .accessibilityHint("Opens the series")
                                            .swipeActions {
                                                Button("Remove", role: .destructive) {
                                                    series.hiddenFromHistoryAt = .now
                                                    try? modelContext.save()
                                                }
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
                    for series in savedSeries { series.hiddenFromHistoryAt = .now }
                    try? modelContext.save()
                }
            } message: {
                Text("Comics and saved series stay in your library.")
            }
            .modifier(ReaderCover(comicID: $openID))
            .navigationDestination(for: OPDSLocation.self) { OPDSFeedView(location: $0) }
            .komgaDestinations()
        }
    }
}

private extension SavedSeries {
    /// "Chapter 12 · Ch. 12 of 48 · Page 3".
    var historyText: String {
        [lastChapterTitle, progressText, "Page \(lastPage + 1)"].compactMap { $0 }.joined(separator: " · ")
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
