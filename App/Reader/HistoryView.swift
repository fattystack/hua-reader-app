import ReaderCore
import SwiftData
import SwiftUI

/// A local comic or a streamed series, merged into one list.
struct HistoryEntry: Identifiable {
    let item: ReaderCore.LibraryItem
    var comic: ComicRecord?
    var series: SavedSeries?
    var id: String { item.id }

    /// Newest read first, without what was removed from History.
    static func recent(comics: [ComicRecord], series: [SavedSeries]) -> [HistoryEntry] {
        let visible = comics.filter { comic in
            guard let hidden = comic.hiddenFromHistoryAt else { return true }
            return (comic.lastReadAt ?? .distantPast) > hidden
        }
        let streamed = series.filter { series in
            guard let read = series.lastReadAt else { return false }
            return read > (series.hiddenFromHistoryAt ?? .distantPast)
        }
        var byID: [String: HistoryEntry] = [:]
        for comic in visible { byID[comic.id.uuidString] = HistoryEntry(item: comic.libraryItem(), comic: comic) }
        for series in streamed {
            let id = "series:\(series.serverID?.uuidString ?? ""):\(series.seriesID)"
            let item = ReaderCore.LibraryItem(id: id, title: series.title, addedAt: series.addedAt, lastReadAt: series.lastReadAt, categoryID: nil)
            byID[id] = HistoryEntry(item: item, series: series)
        }
        return LibraryOrganizer.recentlyRead(byID.values.map(\.item)).compactMap { byID[$0.id] }
    }

    fileprivate static func groups(_ entries: [HistoryEntry]) -> [(day: Date, entries: [HistoryEntry])] {
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return LibraryOrganizer.groupedByDay(entries.map(\.item)).map { group in
            (group.day, group.items.compactMap { byID[$0.id] })
        }
    }
}

/// The History segment of the Updates page.
struct HistoryRows: View {
    let entries: [HistoryEntry]
    @Binding var path: NavigationPath
    let openComic: (UUID) -> Void
    @Environment(\.modelContext) private var modelContext
    @Query private var servers: [ServerRecord]
    @Query private var extensions: [InstalledExtensionRecord]

    var body: some View {
        if entries.isEmpty {
            ContentUnavailableView {
                Label("No reading history", systemImage: "clock")
            } description: {
                Text("Comics you open will show up here so you can resume.")
            }
            .feedPlainRow(top: 60)
        } else {
            ForEach(HistoryEntry.groups(entries), id: \.day) { group in
                FeedDayHeader(day: group.day)
                ForEach(group.entries) { entry in
                    row(entry).feedCardRow(first: entry.id == group.entries.first?.id, last: entry.id == group.entries.last?.id)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: HistoryEntry) -> some View {
        if let comic = entry.comic {
            comicRow(comic)
        } else if let series = entry.series {
            seriesRow(series)
        }
    }

    private func comicRow(_ comic: ComicRecord) -> some View {
        let series = comic.seriesName.flatMap { $0.isEmpty ? nil : $0 }
        let title = series ?? comic.title
        let subtitle = UpdateFeed.historyLine(chapter: series == nil ? nil : comic.title, page: comic.pageSummary, time: comic.lastReadAt?.readTime)
        return Button { openComic(comic.id) } label: {
            FeedRow(title: title, subtitle: subtitle) {
                FileImage(url: LibraryFiles.pageURL(id: comic.id, file: comic.coverFileName), maxPixel: 240)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(subtitle)")
        .accessibilityHint("Resumes reading")
        .swipeActions {
            Button("Remove", role: .destructive) {
                comic.hiddenFromHistoryAt = .now
                try? modelContext.save()
            }
        }
    }

    private func seriesRow(_ series: SavedSeries) -> some View {
        let route = series.route(servers: servers, extensions: extensions)
        let missingSource = series.isExternal && route == nil
        let subtitle = missingSource
            ? "Source not installed"
            : UpdateFeed.historyLine(chapter: series.lastChapterTitle, page: "Page \(series.lastPage + 1)", time: series.lastReadAt?.readTime)
        return Button {
            if let route { path.append(route) }
        } label: {
            FeedRow(title: series.title, subtitle: subtitle) { cover(series, missingSource: missingSource) }
        }
        .buttonStyle(.plain)
        .disabled(route == nil)
        .accessibilityLabel("\(series.title), \(subtitle)")
        .accessibilityHint(missingSource ? "Install the source to open this series" : "Opens the series")
        .swipeActions {
            Button("Remove", role: .destructive) {
                series.hiddenFromHistoryAt = .now
                try? modelContext.save()
            }
        }
    }

    @ViewBuilder
    private func cover(_ series: SavedSeries, missingSource: Bool) -> some View {
        if missingSource {
            Rectangle().fill(.quaternary)
        } else if let pkg = series.externalPkg {
            ExternalCover(pkg: pkg, source: series.externalSource, url: series.thumbnailURL ?? "", fills: true)
        } else {
            let server = servers.first { $0.id == series.serverID }
            OPDSThumbnail(url: server?.resolved(series.thumbnailURL), source: server?.source ?? ServerSource(id: UUID(), username: ""), fills: true)
        }
    }
}

private extension Date {
    var readTime: String { formatted(date: .omitted, time: .shortened) }
}

private extension ComicRecord {
    var pageSummary: String {
        progress == .finished ? "Finished" : "Page \(lastPage + 1) of \(pageCount)"
    }
}
