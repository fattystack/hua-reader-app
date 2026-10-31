import ReaderCore
import SwiftData
import SwiftUI

/// New chapters and reading history on one page, pushed from the Library menu.
struct UpdatesView: View {
    enum Segment: String, CaseIterable, Identifiable {
        case newChapters = "New chapters"
        case history = "History"

        var id: Self { self }
    }

    /// A chapter resolved from its update, ready to open or download.
    private enum Chapter {
        case komga(KomgaBook, KomgaServer)
        /// `entry` is nil once the chapter has moved off the page it was found on.
        case opds(OPDSEntry?, OPDSLocation)
    }

    private static let scrollSpace = "updates"
    /// The navigation bar's bottom on the shortest screen. A row reports nothing once it leaves the list, so this can't be 0.
    private static let barHeight: CGFloat = 64

    @Binding var path: NavigationPath
    @Environment(\.modelContext) private var modelContext
    @Environment(DownloadQueue.self) private var downloads
    @Environment(ImportController.self) private var importer
    @Query(sort: \UpdateRecord.foundAt, order: .reverse) private var updates: [UpdateRecord]
    @Query(sort: \ComicRecord.addedAt, order: .reverse) private var comics: [ComicRecord]
    @Query private var savedSeries: [SavedSeries]
    @Query private var servers: [ServerRecord]
    @AppStorage(ChapterAlerts.checkedAtKey) private var checkedAt = 0.0
    @AppStorage(ChapterAlerts.seenAtKey) private var updatesSeenAt = 0.0
    @State private var segment: Segment
    @State private var refreshing = false
    @State private var titleScrolledAway = false
    @State private var confirmClear = false
    @State private var openID: UUID?
    @State private var streaming: KomgaChapter?
    /// The update being looked up on its server.
    @State private var resolving: String?
    @State private var errorMessage: String?

    init(segment: Segment, path: Binding<NavigationPath>) {
        _segment = State(initialValue: segment)
        _path = path
    }

    var body: some View {
        let history = segment == .history ? HistoryEntry.recent(comics: comics, series: savedSeries) : []
        List {
            titleRow
            UpdatesSegmentControl(selection: $segment).feedPlainRow(top: 20)
            switch segment {
            case .newChapters: newChapters
            case .history: HistoryRows(entries: history, path: $path) { openID = $0 }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .environment(\.defaultMinListRowHeight, 0)
        .coordinateSpace(.named(Self.scrollSpace))
        .refreshable { await refresh() }
        .navigationTitle("Updates")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The title lives in the page so it can share a row with refresh, and takes over here once scrolled away.
            ToolbarItem(placement: .principal) {
                Text("Updates").font(.headline)
                    .opacity(titleScrolledAway ? 1 : 0)
                    .accessibilityHidden(!titleScrolledAway)
            }
            if !history.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Clear history", systemImage: "trash", role: .destructive) { confirmClear = true }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("History actions")
                }
            }
        }
        .confirmationDialog("Clear reading history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear history", role: .destructive, action: clearHistory)
        } message: {
            Text("Comics and saved series stay in your library.")
        }
        .navigationDestination(for: OPDSBook.self) { OPDSBookView(book: $0) }
        .modifier(ReaderCover(comicID: $openID))
        .fullScreenCover(item: $streaming) { KomgaChapterReader(chapter: $0) }
        .komgaAlert($errorMessage)
        .onAppear(perform: markSeen)
        .onDisappear(perform: markSeen)
        .onChange(of: segment, markSeen)
    }

    private var titleRow: some View {
        HStack(spacing: 0) {
            Text("Updates")
                .font(Theme.largeTitle).tracking(Theme.largeTitleTracking).foregroundStyle(Theme.label)
                .lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if segment == .newChapters {
                Button { Task { await refresh() } } label: {
                    Group {
                        if refreshing { ProgressView() } else { Image(systemName: "arrow.clockwise").font(.title3) }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.label)
                .disabled(refreshing)
                .accessibilityLabel("Check for updates")
            }
        }
        .frame(minHeight: 44)
        .onGeometryChange(for: Bool.self) { $0.frame(in: .named(Self.scrollSpace)).maxY < Self.barHeight } action: { titleScrolledAway = $0 }
        .feedPlainRow(top: 4)
    }

    @ViewBuilder
    private var newChapters: some View {
        let checked = checkedAt > 0 ? Date(timeIntervalSince1970: checkedAt) : nil
        if let caption = UpdateFeed.caption(checkedAt: checked, new: updates.filter { $0.readAt == nil }.count) {
            Text(caption).font(Theme.caption).foregroundStyle(Theme.secondary).feedPlainRow(top: 12)
        }
        if updates.isEmpty {
            ContentUnavailableView {
                Label { Text("No updates") } icon: { Image(systemName: "bell").foregroundStyle(Theme.secondary) }
            } description: {
                Text("New chapters from your servers will appear here. Pull down to check now.")
            }
            .feedPlainRow(top: 60)
        } else {
            ForEach(UpdateFeed.groupByDay(updates, date: \.foundAt), id: \.day) { group in
                FeedDayHeader(day: group.day)
                ForEach(group.items) { update in
                    row(update).feedCardRow(first: update.id == group.items.first?.id, last: update.id == group.items.last?.id)
                }
            }
        }
    }

    private func row(_ update: UpdateRecord) -> some View {
        let unread = update.readAt == nil
        let source = servers.first { $0.id == update.serverID }?.source ?? ServerSource(id: UUID(), username: "")
        return Button { open(update) } label: {
            FeedRow(title: update.seriesTitle, subtitle: update.chapterTitle, unread: unread, read: !unread) {
                OPDSThumbnail(url: update.thumbnailURL.flatMap(URL.init), source: source, fills: true)
                    .overlay { if resolving == update.key { ProgressView() } }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(update.seriesTitle), \(update.chapterTitle)")
        .accessibilityValue(unread ? "Unread" : "")
        .swipeActions(allowsFullSwipe: false) { actions(update, swipe: true) }
        .contextMenu {
            actions(update, swipe: false)
            Button("Open series", systemImage: "books.vertical") { openSeries(update) }
        }
    }

    @ViewBuilder
    private func actions(_ update: UpdateRecord, swipe: Bool) -> some View {
        if localComic(update) == nil {
            Button("Download", systemImage: "arrow.down") { download(update) }.tint(swipe ? Theme.secondary : nil)
        }
        if update.readAt == nil {
            Button("Mark as read", systemImage: "checkmark") { markRead(update) }.tint(swipe ? Theme.accent : nil)
        }
    }

    /// Only New chapters clears the Library dot: the clock lands on History, where new chapters aren't on screen.
    private func markSeen() {
        if segment == .newChapters { updatesSeenAt = Date.now.timeIntervalSince1970 }
    }

    private func markRead(_ update: UpdateRecord) {
        update.readAt = .now
        try? modelContext.save()
    }

    private func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        _ = await ChapterAlerts.refresh(container: modelContext.container, notify: false)
        refreshing = false
    }

    private func clearHistory() {
        for comic in comics { comic.hiddenFromHistoryAt = .now }
        for series in savedSeries { series.hiddenFromHistoryAt = .now }
        try? modelContext.save()
    }

    /// The chapter's downloaded file. Bare titles like "Chapter 3" repeat across series, so both have to match.
    private func localComic(_ update: UpdateRecord) -> ComicRecord? {
        let stem = DownloadItem.stem(of: update.chapterTitle)
        return comics.first { $0.title == stem && $0.seriesName == update.seriesTitle }
    }

    private func open(_ update: UpdateRecord) {
        if let comic = localComic(update) {
            markRead(update)
            openID = comic.id
            return
        }
        resolve(update) { chapter in
            markRead(update)
            switch chapter {
            case let .komga(book, server):
                streaming = KomgaChapter(book: book, server: server, series: update.seriesTitle)
            case let .opds(entry?, location):
                // Plain OPDS can't stream, so the chapter opens on its download page.
                path.append(OPDSBook(source: location.source, entry: entry, series: update.seriesTitle, feed: location.url))
            case let .opds(nil, location):
                path.append(location)
            }
        }
    }

    private func download(_ update: UpdateRecord) {
        resolve(update) { chapter in
            switch chapter {
            case let .komga(book, server):
                downloads.add([book], series: update.seriesTitle, api: server.api, source: server.source, importer: importer, context: modelContext)
            case let .opds(entry?, location):
                downloads.add([entry], series: update.seriesTitle, source: location.source, importer: importer, context: modelContext)
            case let .opds(nil, location):
                path.append(location)
            }
        }
    }

    private func openSeries(_ update: UpdateRecord) {
        resolve(update) { chapter in
            switch chapter {
            case let .komga(book, server):
                guard let id = book.seriesId else { return }
                path.append(KomgaBooksRoute(server: server, series: KomgaSeries(id: id, name: update.seriesTitle, booksCount: 0)))
            case let .opds(_, location):
                path.append(location)
            }
        }
    }

    private func resolve(_ update: UpdateRecord, then use: @escaping (Chapter) -> Void) {
        guard resolving == nil else { return }
        resolving = update.key
        Task {
            do {
                use(try await chapter(of: update))
            } catch {
                errorMessage = LoadFailure.reason(error)
            }
            resolving = nil
        }
    }

    private func chapter(of update: UpdateRecord) async throws -> Chapter {
        guard let server = servers.first(where: { $0.id == update.serverID }), let base = URL(string: server.urlString) else {
            throw ServerError.network("This server is no longer in your library.")
        }
        if server.kind == .komga {
            let api = KomgaAPI(base: base)
            let id = update.key.components(separatedBy: "/").last ?? ""
            let book: KomgaBook = try await komgaGet(api.book(id), source: server.source)
            return .komga(book, KomgaServer(source: server.source, api: api, title: server.name))
        }
        let feed = update.linkURL.flatMap(URL.init) ?? base
        let entries = try await ServerClient.feed(feed, source: server.source).entries
        return .opds(
            entries.first { update.key.hasSuffix("/\($0.id)") },
            OPDSLocation(source: server.source, url: feed, title: update.seriesTitle)
        )
    }
}

private struct KomgaChapter: Identifiable {
    let book: KomgaBook
    let server: KomgaServer
    let series: String

    var id: String { book.id }
}

/// A Komga chapter opened straight from Updates, without going through its series page.
private struct KomgaChapterReader: View {
    let chapter: KomgaChapter
    @Environment(\.modelContext) private var modelContext
    @Environment(Trackers.self) private var trackingController

    var body: some View {
        let book = chapter.book
        let server = chapter.server
        let seriesID = book.seriesId ?? ""
        RemoteReaderView(
            cache: server.api.cacheKey(book: book.id).map { "komga/" + $0 }, count: book.media.pagesCount, start: book.startIndex, source: server.source,
            pageURL: { [api = server.api, id = book.id] in api.page(book: id, number: $0 + 1) },
            save: { [api = server.api, id = book.id, count = book.media.pagesCount, source = server.source] index in
                guard let url = api.readProgress(book: id) else { return }
                try await ServerClient.send(url, method: "PATCH", body: KomgaAPI.progressBody(index: index, count: count), source: source)
            },
            finished: { [tracking = trackingController, title = book.title, series = chapter.series] in
                Task { await tracking.recordFinished(title: title, series: series) }
            },
            visit: { page in
                SavedSeries.recordRead(
                    modelContext, server: server.source.id, series: seriesID, title: chapter.series,
                    thumbnail: server.api.seriesThumbnail(seriesID)?.absoluteString, chapter: book.title,
                    number: 0, count: 0, page: page
                )
            },
            title: book.title, series: chapter.series, modeKey: "komga:\(server.source.id):\(seriesID)", chapterID: book.id
        )
    }
}

private struct UpdatesSegmentControl: View {
    @Binding var selection: UpdatesView.Segment
    @ScaledMetric(relativeTo: .subheadline) private var fontSize: CGFloat = 14

    var body: some View {
        HStack(spacing: 0) {
            ForEach(UpdatesView.Segment.allCases) { segment in
                let selected = segment == selection
                Button { selection = segment } label: {
                    Text(segment.rawValue)
                        .font(.system(size: fontSize, weight: selected ? .semibold : .medium))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background {
                            if selected { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(.systemGray4)) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// One row of a feed card: cover, title and one line under it. New chapters and History share it.
struct FeedRow<Cover: View>: View {
    let title: String
    let subtitle: String
    var unread = false
    var read = false
    @ViewBuilder let cover: Cover

    var body: some View {
        HStack(spacing: 14) {
            cover
                .frame(width: 44, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if unread { Circle().fill(Theme.accent).frame(width: 8, height: 8) }
                    Text(title)
                        .font(Theme.row.weight(.semibold))
                        .foregroundStyle(read ? Theme.secondary : Theme.label)
                        .lineLimit(1)
                }
                Text(subtitle).font(Theme.caption).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
    }
}

/// "Today", "Yesterday", then the date, above each day's card.
struct FeedDayHeader: View {
    let day: Date

    private var title: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.month(.abbreviated).day())
    }

    var body: some View {
        Text(title)
            .font(Theme.sectionHeader).tracking(Theme.sectionHeaderTracking).foregroundStyle(Theme.label)
            .accessibilityAddTraits(.isHeader)
            .feedPlainRow(top: Theme.sectionGap, bottom: 10)
    }
}

extension View {
    /// A List row on the page itself, outside the cards.
    func feedPlainRow(top: CGFloat, bottom: CGFloat = 0) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets(top: top, leading: Theme.margin, bottom: bottom, trailing: Theme.margin))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    /// A List row that draws its part of an inset card. The system's inset style can't take the design's radius.
    func feedCardRow(first: Bool, last: Bool) -> some View {
        let radius: CGFloat = 16
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: first ? radius : 0, bottomLeadingRadius: last ? radius : 0,
            bottomTrailingRadius: last ? radius : 0, topTrailingRadius: first ? radius : 0, style: .continuous
        )
        return background(Theme.surface, in: shape)
            .overlay(alignment: .top) {
                if !first { Rectangle().fill(Theme.separator).frame(height: 0.5) }
            }
            .contentShape(.contextMenuPreview, shape)
            .listRowInsets(EdgeInsets(top: 0, leading: Theme.margin, bottom: 0, trailing: Theme.margin))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}
