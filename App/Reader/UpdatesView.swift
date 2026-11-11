import ReaderCore
import SwiftData
import SwiftUI

/// UX 17: Updates and History on one page pushed from the Library header. A segmented control switches between them.
/// Rows are cover, title and chapter only; Download, Mark as read and Open series live on swipe and long-press.
struct UpdatesView: View {
    enum Segment: Hashable {
        case newChapters
        case history
    }

    @State private var segment: Segment
    /// Pushes a series page onto the Library stack, so pages opened from it stack the way they do from a Library card.
    private let open: (LibraryDestination) -> Void

    init(segment: Segment = .newChapters, open: @escaping (LibraryDestination) -> Void) {
        _segment = State(initialValue: segment)
        self.open = open
    }

    var body: some View {
        Group {
            switch segment {
            case .newChapters: NewChaptersSegment(segment: $segment)
            case .history: HistorySegment(segment: $segment, open: open)
            }
        }
        .themedPage()
        .navigationTitle("Updates")
        .navigationBarTitleDisplayMode(.large)
    }
}

/// "New chapters | History": h36 track on the surface colour, the chosen segment raised with 8pt corners.
struct UpdatesSegmentControl: View {
    @Binding var selection: UpdatesView.Segment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            segment(.newChapters, title: "New chapters", identifier: "updates-segment-new")
            segment(.history, title: "History", identifier: "updates-segment-history")
        }
        .padding(2)
        .frame(height: 36)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func segment(_ value: UpdatesView.Segment, title: String, identifier: String) -> some View {
        let selected = selection == value
        return Button {
            if reduceMotion {
                selection = value
            } else {
                withAnimation(.easeInOut(duration: 0.2)) { selection = value }
            }
        } label: {
            Text(title)
                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Theme.label : Theme.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.segmentSelected)
                            .matchedGeometryEffect(id: "selected", in: namespace)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

/// Shared bits of the two segments: day titles and the list chrome.
enum UpdatesPage {
    /// "Today", "Yesterday", then "Oct 20".
    static func dayTitle(_ day: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.month(.abbreviated).day())
    }

    static let rowInsets = EdgeInsets(top: 0, leading: Theme.margin, bottom: 0, trailing: Theme.margin)
    static let rowPadding: CGFloat = 14
    static let coverWidth: CGFloat = 44
    static let coverHeight: CGFloat = 62
    static let gap: CGFloat = 14
    /// Where the hairline between rows starts: past the padding, the cover and the gap.
    static var hairlineInset: CGFloat { rowPadding + coverWidth + gap }
}

/// A plain list whose section headers are the v4 titles and whose rows sit in inset grouped cards.
struct UpdatesListChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listStyle(.plain)
            .listSectionSpacing(0)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .environment(\.defaultMinListRowHeight, 1)
    }
}

/// The segmented control and an optional caption, as the first rows of each segment's list.
struct UpdatesListHeader: View {
    @Binding var segment: UpdatesView.Segment
    var caption: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            UpdatesSegmentControl(selection: $segment)
            if let caption {
                Text(caption)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.secondary)
                    .accessibilityLabel(caption)
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 8)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }
}

/// A day title above a card: 30pt above, 10pt below.
struct UpdatesDayHeader: View {
    let day: Date

    var body: some View {
        Text(UpdatesPage.dayTitle(day))
            .font(Theme.sectionHeader)
            .foregroundStyle(Theme.label)
            .textCase(nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.margin)
            .padding(.top, Theme.sectionGap)
            .padding(.bottom, 10)
            .listRowInsets(EdgeInsets())
    }
}

/// Where a row sits in its day card, which decides the rounded corners and the hairline under it.
enum CardRowPosition {
    case only, first, middle, last

    static func of(_ index: Int, count: Int) -> CardRowPosition {
        if count <= 1 { return .only }
        if index == 0 { return .first }
        if index == count - 1 { return .last }
        return .middle
    }

    var roundsTop: Bool { self == .only || self == .first }
    var roundsBottom: Bool { self == .only || self == .last }
}

/// Inset grouped card look for a plain list row: surface fill with the card's corners, and a hairline inset past the cover.
struct UpdateCardRow: ViewModifier {
    let position: CardRowPosition
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        let top: CGFloat = position.roundsTop ? Theme.groupRadius : 0
        let bottom: CGFloat = position.roundsBottom ? Theme.groupRadius : 0
        content
            .overlay(alignment: .bottom) {
                if !position.roundsBottom {
                    Theme.separator
                        .frame(height: 1 / scale)
                        .padding(.leading, UpdatesPage.hairlineInset)
                }
            }
            .listRowInsets(UpdatesPage.rowInsets)
            .listRowSeparator(.hidden)
            .listRowBackground(
                UnevenRoundedRectangle(
                    topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top,
                    style: .continuous
                )
                .fill(Theme.surface)
                .padding(.horizontal, Theme.margin)
            )
    }
}

/// How a row's title reads: an unread chapter is white with a dot, a read one grey, and History rows plain white.
enum UpdateRowTone {
    case unread, read, plain
}

/// The one row both segments use: cover 44 by 62, title, one line of detail. Nothing trails it.
struct UpdateRow<Cover: View>: View {
    let title: String
    let subtitle: String
    var tone: UpdateRowTone = .plain
    /// A spinner while the chapter is being fetched.
    var busy = false
    @ViewBuilder let cover: () -> Cover

    var body: some View {
        HStack(spacing: UpdatesPage.gap) {
            UpdateRowCover(cover: cover)
            UpdateRowText(title: title, subtitle: subtitle, tone: tone)
            Spacer(minLength: 0)
            if busy { ProgressView() }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, UpdatesPage.rowPadding)
        .contentShape(Rectangle())
    }
}

/// An Updates or History row's cover: 44 by 62 with the thumbnail corners.
struct UpdateRowCover<Cover: View>: View {
    @ViewBuilder let cover: () -> Cover

    var body: some View {
        cover()
            .frame(width: UpdatesPage.coverWidth, height: UpdatesPage.coverHeight)
            .clipShape(RoundedRectangle(cornerRadius: Theme.thumbRadius, style: .continuous))
    }
}

/// An Updates or History row's title and one line of detail.
struct UpdateRowText: View {
    let title: String
    let subtitle: String
    var tone: UpdateRowTone = .plain

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if tone == .unread {
                    Circle().fill(Theme.accent).frame(width: 8, height: 8)
                }
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tone == .read ? Theme.secondary : Theme.label)
                    .lineLimit(1)
            }
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// A Komga chapter the list opened: the book, its server and the names the reader shows.
private struct KomgaUpdateReading: Identifiable {
    let server: KomgaServer
    let serverID: UUID
    let book: KomgaBook
    let seriesTitle: String
    var id: String { book.id }
    var modeKey: String { "komga:\(serverID):\(book.seriesId ?? "")" }
}

/// Where a tap or Open series lands when it is a page rather than the reader.
private enum UpdatePush: Hashable {
    case book(OPDSBook)
    case feed(OPDSLocation)
    case server(KomgaServer)
    case series(KomgaBooksRoute)
}

/// New chapters: every update the checks found, newest day first, in inset cards.
private struct NewChaptersSegment: View {
    @Binding var segment: UpdatesView.Segment
    @Environment(\.modelContext) private var modelContext
    @Environment(DownloadQueue.self) private var downloads
    @Environment(ImportController.self) private var importer
    @Environment(Trackers.self) private var trackers
    @Query(sort: \UpdateRecord.foundAt, order: .reverse) private var updates: [UpdateRecord]
    @Query private var servers: [ServerRecord]
    @AppStorage(ChapterAlerts.checkedAtKey) private var checkedAt = 0.0
    @AppStorage(ChapterAlerts.seenAtKey) private var updatesSeenAt = 0.0
    /// The key of the update being fetched; one at a time.
    @State private var opening: String?
    @State private var refreshing = false
    @State private var reading: KomgaUpdateReading?
    @State private var pushed: UpdatePush?
    @State private var errorMessage: String?

    private var caption: String? {
        UpdateFeed.caption(
            checkedAt: checkedAt > 0 ? Date(timeIntervalSince1970: checkedAt) : nil,
            unread: updates.filter { !$0.isRead }.count
        )
    }

    var body: some View {
        List {
            UpdatesListHeader(segment: $segment, caption: caption)
            if updates.isEmpty {
                ContentUnavailableView {
                    Label { Text("No updates") } icon: { Image(systemName: "bell").foregroundStyle(Theme.secondary) }
                } description: {
                    Text("New chapters from your servers will appear here. Pull down to check now.")
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else {
                ForEach(UpdateFeed.groupByDay(updates, date: \.foundAt), id: \.day) { group in
                    Section {
                        ForEach(Array(group.items.enumerated()), id: \.element.persistentModelID) { index, update in
                            row(update)
                                .modifier(UpdateCardRow(position: CardRowPosition.of(index, count: group.items.count)))
                        }
                    } header: {
                        UpdatesDayHeader(day: group.day)
                    }
                }
            }
        }
        .modifier(UpdatesListChrome())
        .refreshable { await refresh() }
        .toolbar { refreshToolbar }
        .navigationDestination(item: $pushed) { push in
            switch push {
            case .book(let book): OPDSBookView(book: book)
            case .feed(let location): OPDSFeedView(location: location)
            case .server(let server): KomgaLibrariesView(server: server)
            case .series(let route): KomgaBooksView(route: route)
            }
        }
        .fullScreenCover(item: $reading) { item in
            RemoteReaderView(
                cache: item.server.api.cacheKey(book: item.book.id).map { "komga/" + $0 },
                count: item.book.media.pagesCount, start: item.book.startIndex, source: item.server.source,
                pageURL: { [api = item.server.api, id = item.book.id] in api.page(book: id, number: $0 + 1) },
                save: { [api = item.server.api, id = item.book.id, count = item.book.media.pagesCount, source = item.server.source] index in
                    guard let url = api.readProgress(book: id) else { return }
                    try await ServerClient.send(
                        url, method: "PATCH", body: KomgaAPI.progressBody(index: index, count: count), source: source
                    )
                },
                finished: { [trackers = trackers, title = item.book.title, series = item.seriesTitle] in
                    Task { await trackers.recordFinished(title: title, series: series) }
                },
                visit: { page in recordVisit(item, page: page) },
                title: item.book.title, series: item.seriesTitle, modeKey: item.modeKey,
                chapterID: item.book.id
            )
        }
        .alert(
            "Couldn't open chapter",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear(perform: markSeen)
        .onDisappear(perform: markSeen)
    }

    /// Refresh has no fill; on iOS 26 the item's shared background would put it on glass.
    @ToolbarContentBuilder
    private var refreshToolbar: some ToolbarContent {
        if #available(iOS 26, *) {
            ToolbarItem(placement: .topBarTrailing) { refreshButton }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarTrailing) { refreshButton }
        }
    }

    private var refreshButton: some View {
        Button {
            Task { await refresh() }
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.body.weight(.medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(refreshing)
        .accessibilityLabel("Refresh")
    }

    /// Visiting New chapters is what clears the Library badge. Written only when there is something to clear: the
    /// Library reads this value, and each write rebuilds it, which on every push and pop of this screen landed in the
    /// middle of the navigation animation.
    private func markSeen() {
        let seen = updatesSeenAt > 0 ? Date(timeIntervalSince1970: updatesSeenAt) : nil
        guard UpdateFeed.hasUnseen(newestFoundAt: updates.first?.foundAt, seenAt: seen) else { return }
        updatesSeenAt = Date.now.timeIntervalSince1970
    }

    private func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        _ = await ChapterAlerts.refresh(container: modelContext.container, notify: false)
        // Saved extension series and plugin novels open from the device, so this is one of the times their chapter
        // lists are asked again. A large Library from one source takes minutes, so it carries on after the spinner.
        let container = modelContext.container
        Task {
            // Side by side: other sites, on engines of their own.
            async let series: Void = ExternalSeriesRefresh.refreshLibrary(container: container)
            async let novels: Void = NovelPluginRefresh.refreshLibrary(container: container)
            _ = await (series, novels)
        }
    }

    @ViewBuilder
    private func row(_ update: UpdateRecord) -> some View {
        let server = serverRecord(for: update)
        let unread = !update.isRead
        let canFetch = update.chapterID != nil && server != nil
        Button {
            open(update)
        } label: {
            UpdateRow(
                title: update.seriesTitle, subtitle: update.chapterTitle, tone: unread ? .unread : .read, busy: opening == update.key
            ) {
                OPDSThumbnail(
                    url: update.thumbnailURL.flatMap(URL.init), source: server?.source ?? ServerSource(id: UUID(), username: ""), fills: true
                )
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(unread ? "\(update.seriesTitle), \(update.chapterTitle), New" : "\(update.seriesTitle), \(update.chapterTitle)")
        .accessibilityHint("Opens the chapter")
        .accessibilityAddTraits(.isButton)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canFetch {
                Button("Download", systemImage: "arrow.down.to.line") { download(update) }.tint(Theme.secondary)
            }
            if unread {
                Button("Mark as read", systemImage: "checkmark") { markRead(update) }.tint(Theme.accent)
            }
        }
        .contextMenu {
            if canFetch {
                Button("Download", systemImage: "arrow.down.to.line") { download(update) }
            }
            if unread {
                Button("Mark as read", systemImage: "checkmark") { markRead(update) }
            }
            if server != nil {
                Button("Open series", systemImage: "books.vertical") { openSeries(update) }
            }
        }
    }

    private func serverRecord(for update: UpdateRecord) -> ServerRecord? {
        servers.first { $0.id == update.serverID }
    }

    private func markRead(_ update: UpdateRecord) {
        update.readAt = .now
        try? modelContext.save()
    }

    /// Opening a chapter reads it: the row turns grey. Komga books open in the reader; OPDS and Kavita entries open their page.
    private func open(_ update: UpdateRecord) {
        markRead(update)
        guard let server = serverRecord(for: update), let url = URL(string: server.urlString) else { return }
        let source = server.source
        let seriesTitle = update.seriesTitle
        switch server.kind {
        case .komga:
            let komga = KomgaServer(source: source, api: KomgaAPI(base: url), title: server.name)
            guard let chapterID = update.chapterID else {
                pushed = .server(komga)
                return
            }
            let serverID = server.id
            run(update.key) {
                let book: KomgaBook = try await komgaGet(komga.api.book(id: chapterID), source: source)
                reading = KomgaUpdateReading(server: komga, serverID: serverID, book: book, seriesTitle: seriesTitle)
            }
        case .opds, .kavita:
            let link = update.linkURL.flatMap(URL.init) ?? url
            let feedLocation = OPDSLocation(source: source, url: link, title: seriesTitle)
            guard let chapterID = update.chapterID else {
                pushed = .feed(feedLocation)
                return
            }
            run(update.key) {
                let feed = try await ServerClient.feed(link, source: source)
                if let entry = feed.entries.first(where: { $0.id == chapterID }) {
                    pushed = .book(OPDSBook(source: source, entry: entry, series: seriesTitle, feed: link))
                } else {
                    pushed = .feed(feedLocation)
                }
            }
        }
    }

    /// Fetches the chapter's file through the queue, as the series page's swipe does.
    private func download(_ update: UpdateRecord) {
        guard let server = serverRecord(for: update), let url = URL(string: server.urlString), let chapterID = update.chapterID else { return }
        let source = server.source
        let seriesTitle = update.seriesTitle
        switch server.kind {
        case .komga:
            let api = KomgaAPI(base: url)
            run(update.key) {
                let book: KomgaBook = try await komgaGet(api.book(id: chapterID), source: source)
                downloads.add([book], series: seriesTitle, api: api, source: source, importer: importer, context: modelContext)
            }
        case .opds, .kavita:
            let link = update.linkURL.flatMap(URL.init) ?? url
            run(update.key) {
                let feed = try await ServerClient.feed(link, source: source)
                guard let entry = feed.entries.first(where: { $0.id == chapterID }) else {
                    throw ServerError.network("That chapter is no longer listed on the server.")
                }
                downloads.add([entry], series: seriesTitle, source: source, importer: importer, context: modelContext)
            }
        }
    }

    /// The series page: Komga needs the book to learn its series; an OPDS feed is the series.
    private func openSeries(_ update: UpdateRecord) {
        guard let server = serverRecord(for: update), let url = URL(string: server.urlString) else { return }
        let source = server.source
        let seriesTitle = update.seriesTitle
        switch server.kind {
        case .komga:
            let komga = KomgaServer(source: source, api: KomgaAPI(base: url), title: server.name)
            guard let chapterID = update.chapterID else {
                pushed = .server(komga)
                return
            }
            run(update.key) {
                let book: KomgaBook = try await komgaGet(komga.api.book(id: chapterID), source: source)
                guard let seriesID = book.seriesId, KomgaAPI.isValidID(seriesID) else {
                    pushed = .server(komga)
                    return
                }
                pushed = .series(KomgaBooksRoute(
                    server: komga, series: KomgaSeries(id: seriesID, name: book.seriesTitle ?? seriesTitle, booksCount: 0)
                ))
            }
        case .opds, .kavita:
            let link = update.linkURL.flatMap(URL.init) ?? url
            pushed = .feed(OPDSLocation(source: source, url: link, title: seriesTitle))
        }
    }

    /// One server round trip at a time; the row shows a spinner meanwhile and a failure becomes the alert.
    private func run(_ key: String, _ work: @escaping @MainActor () async throws -> Void) {
        guard opening == nil else { return }
        opening = key
        Task {
            defer { opening = nil }
            do {
                try await work()
            } catch {
                if let reason = LoadFailure.reason(error) { errorMessage = reason }
            }
        }
    }

    /// Streaming from here leaves the same History entry a visit from the series page would.
    private func recordVisit(_ item: KomgaUpdateReading, page: Int) {
        guard let seriesID = item.book.seriesId else { return }
        SavedSeries.recordRead(
            modelContext, server: item.serverID, series: seriesID, title: item.book.seriesTitle ?? item.seriesTitle,
            thumbnail: item.server.api.seriesThumbnail(seriesID)?.absoluteString, chapter: item.book.title,
            number: 0, count: 0, page: page
        )
    }
}
