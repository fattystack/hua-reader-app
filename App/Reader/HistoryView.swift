import ReaderCore
import SwiftData
import SwiftUI

/// The History segment of the Updates page (UX 17): everything read, newest first, grouped by day, in the same rows
/// as New chapters. Tapping a row resumes the chapter where it was left; tapping the cover opens the series page.
/// Swipe removes a row and the toolbar menu clears the list; neither touches reading progress.
struct HistorySegment: View {
    @Binding var segment: UpdatesView.Segment
    /// Pushes a series page onto the Library stack.
    let open: (LibraryDestination) -> Void
    @Query(sort: \ComicRecord.addedAt, order: .reverse) private var comics: [ComicRecord]
    @Query private var savedSeries: [SavedSeries]
    @Query private var servers: [ServerRecord]
    @Query private var extensions: [InstalledExtensionRecord]
    @Query private var novelPlugins: [InstalledNovelPluginRecord]
    @AppStorage(Privacy.downloadedOnlyKey) private var downloadedOnly = false
    @Environment(\.modelContext) private var modelContext
    @State private var openID: UUID?
    /// Series and files by trimmed name, so each row's cover and destination is a lookup, not a pass over the library.
    @State private var names = HistoryNames()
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
        // Names can change without any count changing (Migrate renames comics in place), so the index is rebuilt on
        // the first lookup of each redraw: one pass per redraw rather than one per row.
        let _ = names.invalidate()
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
            HistoryRow(
                title: comic.title, subtitle: subtitle, hint: "Resumes reading",
                resume: { openID = comic.id },
                openSeries: { open(seriesDestination(for: comic)) }
            ) {
                LibraryCoverView(cover: cover(for: comic), maxPixel: 240)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Remove", role: .destructive) {
                    comic.hiddenFromHistoryAt = .now
                    try? modelContext.save()
                }
            }
        } else if let series = entry.series {
            let subtitle = [series.lastChapterTitle, "Page \(series.lastPage + 1)", time(series.lastReadAt)]
                .compactMap { $0 }.joined(separator: " · ")
            let page = destination(for: series)
            let resumed = destination(for: series, resumes: true)
            HistoryRow(
                title: series.title, subtitle: subtitle,
                hint: page.isBlocked ? "Install the source to open this series" : "Resumes reading",
                resume: page.isBlocked ? nil : { open(resumed) },
                openSeries: page.isBlocked ? nil : { open(page) }
            ) {
                SavedSeriesCover(series: series)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Remove", role: .destructive) {
                    series.hiddenFromHistoryAt = .now
                    try? modelContext.save()
                }
            }
        }
    }

    private func destination(for series: SavedSeries, resumes: Bool = false) -> LibraryDestination {
        .of(series, servers: servers, extensions: extensions, novelPlugins: novelPlugins, resumes: resumes)
    }

    /// The page a downloaded chapter's cover opens, as its Library card would: the series it was downloaded from,
    /// else every file with its series name, else the file's own page.
    private func seriesDestination(for comic: ComicRecord) -> LibraryDestination {
        if !downloadedOnly, let saved = owningSeries(comic) {
            let page = destination(for: saved)
            if !page.isBlocked { return page }
        }
        if let name = comic.seriesName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            let files = names.index(comics: comics, saved: savedSeries).files[name] ?? []
            if files.count > 1 { return .local(LocalSeriesRoute(name: name, chapterIDs: files)) }
        }
        return .comic(comic.id)
    }

    /// The saved series a downloaded chapter belongs to, so its row shows the series cover instead of the chapter's
    /// first page. Same rule as the Library grid: the series name matches exactly one Library series title.
    private func owningSeries(_ comic: ComicRecord) -> SavedSeries? {
        guard let name = comic.seriesName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        let matches = names.index(comics: comics, saved: savedSeries).library[name] ?? []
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

/// A History row: the cover is its own button that opens the series page, the rest of the row resumes reading.
/// No chevron: both ends of the row lead somewhere, so a disclosure arrow on one of them would mislead.
private struct HistoryRow<Cover: View>: View {
    let title: String
    let subtitle: String
    let hint: String
    /// Nil when the series' source is gone; the row stays, showing where the reader was.
    let resume: (() -> Void)?
    let openSeries: (() -> Void)?
    @ViewBuilder let cover: () -> Cover

    var body: some View {
        HStack(spacing: 0) {
            Button { openSeries?() } label: {
                UpdateRowCover(cover: cover)
                    .padding(.vertical, 12)
                    .padding(.leading, UpdatesPage.rowPadding)
                    .padding(.trailing, UpdatesPage.gap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(openSeries == nil)
            .accessibilityLabel("Series page, \(title)")
            .accessibilityHint("Opens the series")
            Button { resume?() } label: {
                UpdateRowText(title: title, subtitle: subtitle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.trailing, UpdatesPage.rowPadding)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(resume == nil)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), \(subtitle)")
            .accessibilityHint(hint)
            .accessibilityAddTraits(.isButton)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// History's name lookups, built once per redraw (see `invalidate`). Rows used to filter every comic and every saved
/// series for each row on each redraw.
@MainActor
final class HistoryNames {
    struct Index {
        /// Comic ids by trimmed series name, in the query's order.
        var files: [String: [UUID]] = [:]
        /// Library series by trimmed title.
        var library: [String: [SavedSeries]] = [:]
    }

    private var built: Index?

    /// Drops the index; the next lookup builds it from the records as they are now.
    func invalidate() { built = nil }

    func index(comics: [ComicRecord], saved: [SavedSeries]) -> Index {
        if let built { return built }
        var index = Index()
        for comic in comics {
            let name = (comic.seriesName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { index.files[name, default: []].append(comic.id) }
        }
        for series in saved where series.inLibrary {
            index.library[series.title.trimmingCharacters(in: .whitespacesAndNewlines), default: []].append(series)
        }
        built = index
        return index
    }
}
