import ReaderCore
import SwiftData
import SwiftUI

/// The History segment of the Updates page (UX 17): everything read, newest first, grouped by day, in the same rows
/// as New chapters. A local comic resumes in the reader; a streamed series opens its page. Swipe removes a row and the
/// toolbar menu clears the list; neither touches reading progress.
struct HistorySegment: View {
    @Binding var segment: UpdatesView.Segment
    @Query(sort: \ComicRecord.addedAt, order: .reverse) private var comics: [ComicRecord]
    @Query private var savedSeries: [SavedSeries]
    @Query private var servers: [ServerRecord]
    @Query private var extensions: [InstalledExtensionRecord]
    @Query private var novelPlugins: [InstalledNovelPluginRecord]
    @AppStorage(Privacy.downloadedOnlyKey) private var downloadedOnly = false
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
            // An extension series has no server: its package and source tell apart two with the same path.
            let id = "series:" + (series.externalKey ?? "\(series.serverID?.uuidString ?? ""):\(series.seriesID)")
            let item = ReaderCore.LibraryItem(id: id, title: series.title, addedAt: series.addedAt, lastReadAt: series.lastReadAt, categoryID: nil)
            byID[id] = Entry(item: item, series: series)
        }
        return LibraryOrganizer.recentlyRead(byID.values.map(\.item)).compactMap { byID[$0.id] }
    }

    private func groups(_ entries: [Entry]) -> [(day: Date, entries: [Entry])] {
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return LibraryOrganizer.groupedByDay(entries.map(\.item)).map { group in
            (group.day, group.items.compactMap { byID[$0.id] })
        }
    }

    var body: some View {
        let recent = recent
        List {
            UpdatesListHeader(segment: $segment)
            if recent.isEmpty {
                ContentUnavailableView {
                    Label("No reading history", systemImage: "clock")
                } description: {
                    Text("Comics you open will show up here so you can resume.")
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else {
                ForEach(groups(recent), id: \.day) { group in
                    Section {
                        ForEach(Array(group.entries.enumerated()), id: \.element.id) { index, entry in
                            row(entry)
                                .modifier(UpdateCardRow(position: CardRowPosition.of(index, count: group.entries.count)))
                        }
                    } header: {
                        UpdatesDayHeader(day: group.day)
                    }
                }
            }
        }
        .modifier(UpdatesListChrome())
        .toolbar {
            if !recent.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Clear history", systemImage: "trash", role: .destructive) { confirmClear = true }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("History actions")
                }
            }
        }
        .confirmationDialog("Clear reading history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear history", role: .destructive) {
                for comic in comics { comic.hiddenFromHistoryAt = .now }
                for series in savedSeries { series.hiddenFromHistoryAt = .now }
                try? modelContext.save()
            }
        } message: {
            Text("Comics and saved series stay in your library.")
        }
        .modifier(ReaderCover(comicID: $openID))
    }

    @ViewBuilder
    private func row(_ entry: Entry) -> some View {
        if let comic = entry.comic {
            let subtitle = [comic.pageSummary, time(comic.lastReadAt)].compactMap { $0 }.joined(separator: " · ")
            Button {
                openID = comic.id
            } label: {
                UpdateRow(title: comic.title, subtitle: subtitle) {
                    LibraryCoverView(cover: cover(for: comic), maxPixel: 240)
                }
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(comic.title), \(subtitle)")
            .accessibilityHint("Resumes reading")
            .accessibilityAddTraits(.isButton)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Remove", role: .destructive) {
                    comic.hiddenFromHistoryAt = .now
                    try? modelContext.save()
                }
            }
        } else if let series = entry.series {
            let subtitle = [series.lastChapterTitle, "Page \(series.lastPage + 1)", time(series.lastReadAt)]
                .compactMap { $0 }.joined(separator: " · ")
            SavedSeriesLink(series: series) {
                UpdateRow(title: series.title, subtitle: subtitle) {
                    SavedSeriesCover(series: series)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(series.title), \(subtitle)")
            .accessibilityHint("Opens the series")
            .accessibilityAddTraits(.isButton)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Remove", role: .destructive) {
                    series.hiddenFromHistoryAt = .now
                    try? modelContext.save()
                }
            }
        }
    }

    /// The saved series a downloaded chapter belongs to, so its row shows the series cover instead of the chapter's
    /// first page. Same rule as the Library grid: the series name matches exactly one Library series title.
    private func owningSeries(_ comic: ComicRecord) -> SavedSeries? {
        guard let name = comic.seriesName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        let matches = savedSeries.filter { $0.inLibrary && $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == name }
        return matches.count == 1 ? matches[0] : nil
    }

    /// The Library grid's cover rules: Downloaded only and a missing server or extension keep the page on the device.
    private func cover(for comic: ComicRecord) -> LibraryCover {
        LibraryCover.of(
            saved: owningSeries(comic), file: comic, downloadedOnly: downloadedOnly, servers: servers, extensions: extensions,
            novelPlugins: novelPlugins
        )
    }

    /// "9:41 PM".
    private func time(_ date: Date?) -> String? {
        date?.formatted(.dateTime.hour().minute())
    }
}

private extension ComicRecord {
    var pageSummary: String {
        if progress == .finished { return "Finished" }
        return isNovel ? "Chapter \(lastPage + 1) of \(pageCount)" : "Page \(lastPage + 1) of \(pageCount)"
    }
}
