import ReaderCore
import SwiftData
import SwiftUI

struct OPDSLocation: Hashable {
    var source: ServerSource
    var url: URL
    var title: String
    /// Pushed from History: a Kavita series page opens its Continue chapter as soon as it has loaded.
    var resumes = false
}

struct OPDSBook: Hashable {
    var source: ServerSource
    var entry: OPDSEntry
    /// The title of the feed the entry was listed in.
    var series: String
    /// The catalog page that lists the entry; lets a streamed chapter reopen its series from History.
    var feed: URL?
}

private extension OPDSEntry {
    /// An EPUB has no pages to stream: it is downloaded and read in the novel reader, like a Komga EPUB.
    /// `downloadAcquisition` only falls back to EPUB when nothing else is downloadable.
    var opensAsNovel: Bool { downloadAcquisition?.kind == .epub }
}

struct OPDSFeedView: View {
    let location: OPDSLocation
    @State private var entries: [OPDSEntry] = []
    @State private var next: URL?
    @State private var search: OPDSSearch?
    @State private var query = ""
    @State private var showingSearch = false
    @State private var loading = false
    @State private var generation = 0
    @State private var errorMessage: String?
    @State private var rangeEntries: [OPDSEntry]?
    @State private var nothingToDownload = false
    @Environment(DownloadQueue.self) private var downloads
    @Environment(ImportController.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @Query private var comics: [ComicRecord]

    /// A Kavita series is a feed of chapters. The server root is a list of series, which stays a catalog.
    private var isKavitaSeries: Bool {
        location.source.kavita != nil && !entries.isEmpty && entries.allSatisfy { $0.navigation == nil }
    }

    var body: some View {
        Group {
            if isKavitaSeries {
                KavitaSeriesScreen(
                    location: location, entries: entries,
                    onLoadMore: next.map { url in { Task { await load(url, append: true) } } },
                    onRefresh: { await load(location.url, append: false) }
                )
            } else {
                catalog
            }
        }
        .themedPage()
        .navigationTitle(location.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if entries.contains(where: { $0.downloadAcquisition != nil }) {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Download all") { Task { await queueEntries { $0 } } }
                        // shortcut: OPDS has no read state, so unread means not in the library yet; same as All.
                        Button("Download unread") { Task { await queueEntries { $0 } } }
                        Button("Download range…") { Task {
                            let feed = await downloadableFeed()
                            let titles = feed.map { DownloadItem.stem(of: $0.title) }
                            if DownloadQueueState.missing(titles, inLibrary: libraryTitles).isEmpty {
                                nothingToDownload = true
                            } else {
                                rangeEntries = feed
                            }
                        } }
                    } label: {
                        Image(systemName: "arrow.down.circle")
                    }
                    .accessibilityLabel("Download options")
                }
            }
        }
        .sheet(isPresented: Binding(get: { rangeEntries != nil }, set: { if !$0 { rangeEntries = nil } })) {
            if let rangeEntries {
                DownloadRangeSheet(count: rangeEntries.count) { from, to in
                    let titles = rangeEntries.map { DownloadItem.stem(of: $0.title) }
                    let picked = DownloadQueueState.range(from: from, to: to, titles: titles, inLibrary: libraryTitles)
                        .map { rangeEntries[$0] }
                    if picked.isEmpty { nothingToDownload = true } else { queue(picked) }
                }
            }
        }
        .modifier(SearchIf(enabled: search != nil, text: $query))
        .onSubmit(of: .search) { Task { await runSearch() } }
        .onChange(of: query) { _, text in
            guard text.isEmpty, showingSearch else { return }
            showingSearch = false
            Task { await load(location.url, append: false) }
        }
        .task { await load(location.url, append: false) }
        .alert("Nothing to download", isPresented: $nothingToDownload) {
            Button("OK") {}
        } message: {
            Text("Everything here is already in your library.")
        }
        .alert(
            "Couldn't load catalog",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var catalog: some View {
        ThemedList {
            ForEach(entries, id: \.self) { entry in
                row(entry)
            }
            if let next {
                Button("Load more") { Task { await load(next, append: true) } }
                    .onAppear { Task { await load(next, append: true) } }
            }
        }
        // Search results are asked again for the same search; otherwise the catalog from its first page.
        .refreshable { if !showingSearch { await load(location.url, append: false) } else { await runSearch() } }
        .overlay {
            if loading && entries.isEmpty {
                ProgressView()
            } else if entries.isEmpty && errorMessage == nil {
                ContentUnavailableView(showingSearch ? "No results" : "Nothing here", systemImage: "books.vertical")
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: OPDSEntry) -> some View {
        if let target = entry.navigation, entry.acquisitions.isEmpty {
            NavigationLink(value: OPDSLocation(source: location.source, url: target, title: entry.title)) {
                Label(entry.title, systemImage: "folder")
            }
        } else {
            NavigationLink(value: OPDSBook(source: location.source, entry: entry, series: location.title, feed: location.url)) {
                HStack(spacing: 12) {
                    OPDSThumbnail(url: entry.thumbnail, source: location.source)
                        .frame(width: 44, height: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).lineLimit(2)
                        if let author = entry.author {
                            Text(author).font(.subheadline).foregroundStyle(Theme.secondary)
                        }
                    }
                }
            }
        }
    }

    private func load(_ url: URL, append: Bool) async {
        guard !loading || !append else { return }
        if !append { generation += 1 }
        let mine = generation
        loading = true
        defer { if mine == generation { loading = false } }
        // The feed as last seen shows at once while the server is asked again; an unchanged feed comes back as a 304.
        var showingSaved = false
        if !append, entries.isEmpty, let saved = await ServerClient.savedFeed(url, source: location.source), mine == generation {
            entries = saved.entries
            next = saved.next
            if !showingSearch { search = saved.search }
            showingSaved = true
        }
        do {
            let feed = try await ServerClient.feed(url, source: location.source)
            guard mine == generation else { return }
            entries = append ? entries + feed.entries : feed.entries
            next = feed.next
            if !showingSearch { search = feed.search }
        } catch {
            guard mine == generation, let reason = LoadFailure.reason(error) else { return }
            // The saved feed stays up; the alert still says the server couldn't be reached.
            if !append, !showingSaved { entries = [] }
            if !showingSaved { next = nil }
            errorMessage = reason
        }
    }

    /// Every entry of this feed that can be downloaded, in feed order, following "next" pages.
    private func downloadableFeed() async -> [OPDSEntry] {
        let rest = await followPages(from: next) { url in
            let feed = try await ServerClient.feed(url, source: location.source)
            return (feed.entries, feed.next)
        }
        if let error = rest.error, let reason = LoadFailure.reason(error) { errorMessage = reason }
        return (entries + rest.items).filter { $0.downloadAcquisition != nil }
    }

    private var libraryTitles: Set<String> { Set(comics.map(\.title)) }

    /// The downloadable entries that are not in the library.
    private func downloadable() async -> [OPDSEntry] {
        let candidates = await downloadableFeed()
        let titles = candidates.map { DownloadItem.stem(of: $0.title) }
        return DownloadQueueState.missing(titles, inLibrary: libraryTitles).map { candidates[$0] }
    }

    private func queueEntries(_ pick: ([OPDSEntry]) -> [OPDSEntry]) async {
        let picked = pick(await downloadable())
        if picked.isEmpty { nothingToDownload = true } else { queue(picked) }
    }

    private func queue(_ picked: [OPDSEntry]) {
        downloads.add(picked, series: location.title, source: location.source, importer: importer, context: modelContext)
    }

    private func runSearch() async {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty, var found = search else { return }
        do {
            if case .description(let url) = found {
                let data = try await ServerClient.data(url, source: location.source)
                guard let template = OPDSParser.openSearchTemplate(data) else { throw OPDSError.notOPDS }
                found = .template(template, base: url)
                search = found
            }
            guard let url = found.url(for: term) else { throw OPDSError.notOPDS }
            showingSearch = true
            await load(url, append: false)
        } catch {
            if let reason = LoadFailure.reason(error) { errorMessage = reason }
        }
    }
}

/// Kavita series page on the shared layout. A chapter still opens its own page, which is where Read and Download lived.
private struct KavitaSeriesScreen: View {
    let location: OPDSLocation
    let entries: [OPDSEntry]
    var onLoadMore: (() -> Void)?
    /// Pull to refresh: the feed asked again from its first page.
    var onRefresh: (@MainActor @Sendable () async -> Void)?

    @Environment(DownloadQueue.self) private var downloads
    @Environment(ImportController.self) private var importer
    @Environment(Trackers.self) private var trackingController
    @Environment(\.modelContext) private var modelContext
    @Query private var comics: [ComicRecord]
    @Query private var servers: [ServerRecord]
    @Query private var savedSeries: [SavedSeries]
    /// The library's titles, built once per change in the library rather than once per chapter row.
    @State private var libraryTitles = LibraryTitles()
    @State private var newestFirst = false
    @State private var opened: OPDSBook?
    @State private var browser: BrowserRequest?
    @State private var opening = false
    @State private var reading: KavitaReading?
    /// The chapter inside the open reader. Separate from `reading` so the cover stays presented.
    @State private var shownReading: KavitaReading?
    @State private var chapterShift: ChapterMotion?
    @State private var readingEntry: OPDSEntry?
    @Namespace private var zoom
    @State private var errorMessage: String?
    @State private var openComic: UUID?
    @State private var showingTracking = false

    private var server: ServerRecord? { servers.first { $0.id == location.source.id } }

    private var saved: SavedSeries? {
        guard let server else { return nil }
        let seriesID = server.stored(location.url)
        return savedSeries.first { $0.serverID == server.id && $0.seriesID == seriesID }
    }

    /// Opened from History, Continue is pressed only once the chapter read last is among the loaded pages: before
    /// then it points at the first unread chapter, and opening that would overwrite where the reader really is.
    private var lastReadIsLoaded: Bool {
        guard saved?.lastReadAt != nil, let title = saved?.lastChapterTitle else { return false }
        return entries.contains { $0.title == title }
    }

    private var chapters: [TitledSeriesChapter] {
        let last = saved?.lastReadAt == nil ? nil : saved?.lastChapterTitle
        return entries.map { TitledSeriesChapter(id: $0.id, title: $0.title, lastReadTitle: last) }
    }

    private var about: SeriesAboutInfo {
        let only = entries.count == 1 ? entries[0].summary ?? "" : ""
        let parsed = SeriesDescription.parse(only, title: location.title)
        let author = entries.compactMap(\.author).first { !$0.isEmpty }
        return SeriesAboutInfo(
            title: location.title, author: author, sourceName: server?.name, summary: parsed.summary,
            alternativeTitles: parsed.alternativeTitles, stats: parsed.stats
        )
    }

    var body: some View {
        // Titles can change without the count changing (Migrate renames comics), so they are gathered again on the
        // first lookup of each redraw: one pass per redraw rather than one per chapter row.
        let _ = libraryTitles.invalidate()
        let shown = SeriesChapterOrder.displayed(
            entries, storedNewestFirst: SeriesDetailCapabilities.kavita.storedNewestFirst, showNewestFirst: newestFirst
        )
        let target = SeriesResume.target(
            in: chapters, storedNewestFirst: SeriesDetailCapabilities.kavita.storedNewestFirst,
            readAgain: SeriesDetailCapabilities.kavita.readAgainWhenFinished
        )
        let resumeEntry = target.flatMap { target in entries.first { $0.id == target.id } }
        let canMarkRead = location.source.kavita != nil
        let readingOrder = SeriesChapterOrder.readingOrder(chapters, storedNewestFirst: SeriesDetailCapabilities.kavita.storedNewestFirst)
            .map { SeriesChapterState(id: $0.chapterID, read: $0.seriesReadState) }
        // Looked up per row; built once rather than scanning every chapter for each one.
        let readStates = Dictionary(readingOrder.map { ($0.id, $0.read) }, uniquingKeysWith: { first, _ in first })
        let position = Dictionary(readingOrder.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let firstUnread = readingOrder.firstIndex { $0.read != .read } ?? readingOrder.count
        SeriesDetailView(
            title: location.title,
            author: about.author,
            meta: server?.name,
            about: about,
            chapters: shown.map { entry in
                let state = readStates[entry.id] ?? .unread
                // Whether anything before this chapter is unread, from one pass over the order; the chapters
                // themselves are listed only when Mark previous is chosen.
                let hasPrevious = canMarkRead && (position[entry.id].map { $0 > firstUnread } ?? false)
                return SeriesChapterItem(
                    id: entry.id,
                    title: entry.title,
                    read: state,
                    progress: state == .inProgress ? progressText(entry) : nil,
                    download: downloadState(entry),
                    open: {
                        if entry.opensAsNovel {
                            openNovel(entry)
                        } else {
                            opened = OPDSBook(source: location.source, entry: entry, series: location.title, feed: location.url)
                        }
                    },
                    markRead: canMarkRead && entry.stream != nil && state != .read ? { markRead([entry]) } : nil,
                    markPreviousRead: hasPrevious ? {
                        let previous = Set(SeriesMarkRead.previous(of: entry.id, in: readingOrder))
                        markRead(entries.filter { previous.contains($0.id) })
                    } : nil
                )
            },
            heading: SeriesDetailCopy.heading(count: entries.count),
            showsChapters: true,
            sort: SeriesDetailCapabilities.kavita.sort ? SeriesSortControl(newestFirst: newestFirst) { newestFirst = $0 } : nil,
            resume: resumeEntry.flatMap { entry in
                guard let target, location.source.kavita != nil, entry.stream != nil || entry.opensAsNovel else { return nil }
                let label = SeriesContinueLabel.text(verb: target.verb, chapterTitle: entry.title)
                return SeriesResumeControl(
                    title: label, accessibilityLabel: "\(label) \(entry.title)", busy: opening
                ) {
                    if entry.opensAsNovel { openNovel(entry) } else { Task { await read(entry) } }
                }
            },
            library: libraryControl,
            // Linked by the series title, which is what a finished chapter is sent under.
            tracking: SeriesDetailCapabilities.kavita.tracking
                ? SeriesTrackingControl(linked: trackingController.isLinked(series: location.title)) { showingTracking = true } : nil,
            download: SeriesDetailCapabilities.kavita.downloads ? downloadControl : nil,
            more: SeriesMoreMenu(
                share: nil,
                openInWebView: webPage.map { url -> () -> Void in
                    { browser = BrowserRequest(url: url, packageID: "kavita:\(location.source.id.uuidString)") }
                },
                migrateName: location.title,
                categories: SeriesCategoriesTarget(seriesName: location.title, saved: saved)
            ),
            isLoading: false,
            isEmpty: false,
            cover: AnyView(OPDSThumbnail(url: entries.first?.thumbnail, source: location.source, fills: true)),
            footer: AnyView(loadMore),
            zoom: zoom,
            // Follows the reader from chapter to chapter, and is kept until the reader has closed.
            readerChapterID: readingEntry?.id,
            autoResume: location.resumes && lastReadIsLoaded,
            refresh: onRefresh
        )
        .inAppBrowser($browser) {}
        .sheet(isPresented: $showingTracking) { TrackingSheet(series: location.title, novel: entries.contains(where: \.opensAsNovel)) }
        .navigationDestination(item: $opened) { book in
            OPDSBookView(book: book, keepSeries: { if saved?.inLibrary != true { addToLibrary() } })
        }
        .modifier(ReaderCover(comicID: $openComic))
        .fullScreenCover(item: $reading, onDismiss: { shownReading = nil; chapterShift = nil; readingEntry = nil }) { original in
            let item = shownReading ?? original
            RemoteReaderView(
                cache: item.session.api.cacheKey(chapter: item.ids.chapterId).map { "kavita/" + $0 },
                count: item.stream.count, start: item.start, source: location.source,
                pageURL: { item.stream.page($0) },
                save: { try await item.session.save(item.ids, index: $0, count: item.stream.count) },
                finished: { [tracking = trackingController, title = readingEntry?.title ?? location.title, series = location.title] in
                    Task { await tracking.recordFinished(title: title, series: series) }
                },
                // The entry this reader opened with: the visit can come on its way out, once `openChapter` has moved on.
                visit: { [entry = readingEntry] page in
                    if let entry { recordVisit(item, entry: entry, page: page) }
                },
                title: readingEntry?.title ?? location.title, series: location.title,
                modeKey: "opds:\(location.source.id):\(location.url.absoluteString)",
                chapters: kavitaChapterLinks, chapterID: String(item.ids.chapterId),
                onOpenChapter: { id, motion in try await openChapter(id, motion: motion) },
                arriving: chapterShift != nil, arrivalMotion: chapterShift ?? .forward
            )
            .id(item.ids.chapterId)
            .readerZoom(in: zoom)
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .task(id: entries.count) {
            // The page shows the chapters, so none of them is new on the Library card any more.
            guard let saved, entries.count > 0 else { return }
            let counted = saved.chapterCount != entries.count
            if counted { saved.chapterCount = entries.count }
            if saved.markChaptersSeen() || counted { try? modelContext.save() }
        }
    }

    private var libraryControl: SeriesLibraryControl? {
        guard SeriesDetailCapabilities.kavita.library, server != nil else { return nil }
        let inLibrary = saved?.inLibrary == true
        let longPress: (() -> Void)? = SeriesDetailCapabilities.kavita.libraryLongPress ? { toggleSaved() } : nil
        return SeriesLibraryControl(
            inLibrary: inLibrary,
            hint: SeriesDetailCopy.libraryHint(inLibrary: inLibrary),
            haptics: false,
            action: toggleSaved,
            longPress: longPress
        )
    }

    @ViewBuilder private var loadMore: some View {
        if let onLoadMore {
            Button("Load more", action: onLoadMore)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.top, 8)
        }
    }

    private func status(of entry: OPDSEntry) -> ChapterDownloadStatus {
        let item = entry.downloadAcquisition.flatMap { downloads.item($0.url) }
        let stem = DownloadItem.stem(of: entry.title)
        return DownloadQueueState.status(of: item, stem: stem, library: libraryTitles.cached(comics).contains(stem) ? [stem] : [])
    }

    private func downloadState(_ entry: OPDSEntry) -> SeriesChapterDownload {
        let offer = SeriesDownloadOffer.offer(
            sourceDownloads: SeriesDetailCapabilities.kavita.downloads, canFetch: entry.downloadAcquisition != nil, status: status(of: entry)
        )
        switch offer {
        case .hidden:
            return .unavailable
        case .ready:
            return .ready { download([entry]) }
        case .busy:
            return .busy
        case .done:
            let comic = localCopy(of: entry)
            return .done(open: comic.map { comic -> () -> Void in { openComic = comic.id } })
        }
    }

    /// Downloading a chapter keeps its series: one not in the Library is saved there first.
    private func download(_ entries: [OPDSEntry]) {
        guard !entries.isEmpty else { return }
        if saved?.inLibrary != true { addToLibrary() }
        downloads.add(entries, series: location.title, source: location.source, importer: importer, context: modelContext)
    }

    /// Next 1, 5 and 10, All unread and All over the chapters the feed offers a file for, in reading order.
    private var downloadControl: SeriesDownloadControl {
        let ordered = SeriesChapterOrder.readingOrder(entries, storedNewestFirst: SeriesDetailCapabilities.kavita.storedNewestFirst)
            .filter { $0.downloadAcquisition != nil }
        let states = Dictionary(chapters.map { ($0.chapterID, $0.seriesReadState) }, uniquingKeysWith: { first, _ in first })
        let candidates = ordered.map { entry in
            SeriesDownloadCandidate(id: entry.id, read: states[entry.id] ?? .unread, status: status(of: entry))
        }
        return SeriesDownloadControl(rows: SeriesDownloadPick.availability(in: candidates)) { scope in
            let ids = Set(SeriesDownloadPick.ids(scope, in: candidates))
            download(ordered.filter { ids.contains($0.id) })
        }
    }

    /// "Page 3 of 22" for the chapter the series record says is under way; the stream knows the page count.
    private func progressText(_ entry: OPDSEntry) -> String? {
        guard let saved, saved.lastReadAt != nil else { return nil }
        return SeriesDetailCopy.pageText(page: saved.lastPage + 1, of: entry.stream?.count ?? 0)
    }

    /// The series in Kavita's own web app, or the server when the feed gives no chapter ids to build the page from.
    private var webPage: URL? {
        guard let api = location.source.kavita else { return nil }
        guard let ids = entries.lazy.compactMap({ $0.stream }).compactMap({ KavitaIDs(streamURL: $0.url) }).first else { return api.base }
        return api.base.appendingPathComponent("library/\(ids.libraryId)/series/\(ids.seriesId)")
    }

    /// Tells Kavita each chapter reached its last page, as finishing it in the reader would.
    private func markRead(_ entries: [OPDSEntry]) {
        guard let api = location.source.kavita else { return }
        let targets = entries.compactMap { entry -> (OPDSStream, KavitaIDs)? in
            guard let stream = entry.stream, let ids = KavitaIDs(streamURL: stream.url) else { return nil }
            return (stream, ids)
        }
        guard !targets.isEmpty else { return }
        Task {
            do {
                let session = try await KavitaSession.open(api, source: location.source)
                for (stream, ids) in targets {
                    try await session.save(ids, index: max(0, stream.count - 1), count: stream.count)
                }
            } catch {
                if let reason = LoadFailure.reason(error) { errorMessage = reason }
            }
        }
    }

    /// The library copy the queue imported for this chapter, matched by title like the row's open button.
    private func localCopy(of entry: OPDSEntry) -> ComicRecord? {
        let stem = DownloadItem.stem(of: entry.title)
        return comics.first { $0.title == stem || $0.title == entry.title }
    }

    /// An EPUB has no pages to stream: a downloaded copy opens in the novel reader, otherwise it is fetched first.
    // shortcut: the novel reader keeps its progress locally; Kavita-side progress for EPUBs is not read or written,
    // so Start/Continue here follows the streamed chapters only.
    private func openNovel(_ entry: OPDSEntry) {
        if let local = localCopy(of: entry) {
            openComic = local.id
        } else {
            download([entry])
        }
    }

    private func toggleSaved() {
        guard let saved, saved.inLibrary else { return addToLibrary() }
        if saved.lastReadAt == nil { modelContext.delete(saved) } else { saved.inLibrary = false }
        try? modelContext.save()
    }

    private func addToLibrary() {
        guard let server else { return }
        SavedSeries.addServerSeries(
            modelContext, server: server.id, series: server.stored(location.url), title: location.title,
            thumbnail: entries.first?.thumbnail.map(server.stored), chapterCount: entries.count
        )
    }

    private var kavitaChapterLinks: [ReaderChapterLink] {
        let oldestFirst = SeriesChapterOrder.readingOrder(
            entries, storedNewestFirst: SeriesDetailCapabilities.kavita.storedNewestFirst
        )
        return oldestFirst.compactMap { entry in
            guard let stream = entry.stream, let ids = KavitaIDs(streamURL: stream.url) else { return nil }
            let stem = DownloadItem.stem(of: entry.title)
            let local = comics.first { $0.title == stem || $0.title == entry.title }
            return ReaderChapterLink(
                id: String(ids.chapterId), title: entry.title, pageCount: stream.count, dateText: nil,
                downloaded: local != nil, coverURL: local.flatMap { LibraryFiles.pageURL(id: $0.id, file: $0.coverFileName) }
            )
        }
    }

    private func read(_ entry: OPDSEntry) async {
        guard let api = location.source.kavita, let stream = entry.stream, let ids = KavitaIDs(streamURL: stream.url) else { return }
        opening = true
        defer { opening = false }
        do {
            let session = try await KavitaSession.open(api, source: location.source)
            let start = max(0, min(try await session.startPage(chapter: ids.chapterId), stream.count - 1))
            readingEntry = entry
            reading = KavitaReading(session: session, ids: ids, stream: stream, start: start)
        } catch {
            if let reason = LoadFailure.reason(error) { errorMessage = reason }
        }
    }

    /// The same Kavita open as `read`, used when the reader moves to another chapter.
    private func openChapter(_ id: String, motion: ChapterMotion) async throws {
        guard let entry = entries.first(where: { entry in
            guard let stream = entry.stream, let ids = KavitaIDs(streamURL: stream.url) else { return false }
            return String(ids.chapterId) == id
        }), let api = location.source.kavita, let stream = entry.stream, let ids = KavitaIDs(streamURL: stream.url) else { return }
        let session = try await KavitaSession.open(api, source: location.source)
        let start = max(0, min(try await session.startPage(chapter: ids.chapterId), stream.count - 1))
        chapterShift = motion
        readingEntry = entry
        shownReading = KavitaReading(session: session, ids: ids, stream: stream, start: start)
    }

    private func recordVisit(_ item: KavitaReading, entry: OPDSEntry, page: Int) {
        guard let server else { return }
        SavedSeries.recordRead(
            modelContext, server: server.id, series: server.stored(location.url), title: location.title,
            thumbnail: entry.thumbnail.map(server.stored), chapter: entry.title,
            number: ChapterProgress.number(of: entry.id, in: entries.map(\.id)), count: entries.count, page: page
        )
    }
}

private struct SearchIf: ViewModifier {
    var enabled: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if enabled {
            content.searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search catalog")
        } else {
            content
        }
    }
}

struct OPDSThumbnail: View {
    let url: URL?
    let source: ServerSource
    /// The series page supplies its own 112×168 clip. Lists keep the small corner radius.
    var fills = false
    @State private var image: UIImage?

    private static func key(_ url: URL) -> String { "server:\(url.absoluteString)" }

    var body: some View {
        // A cover in memory draws on the first frame, so one scrolled back into a list doesn't flash its placeholder.
        let shown = image ?? url.flatMap { RemoteCoverCache.image(for: Self.key($0)) }
        thumbnail(shown)
        // Downsampled off the main thread and kept in memory, so long catalog lists scroll without decoding on the main thread.
        // The bytes are kept on disk too, so a cover seen before shows without asking the server.
        .task(id: url) {
            image = nil // a reused row must not keep the previous entry's thumbnail
            guard let url else { return }
            let key = Self.key(url)
            if let cached = RemoteCoverCache.image(for: key) { image = cached; return }
            guard let data = try? await ServerClient.data(url, source: source, cache: .reuse),
                  let loaded = await RemoteCoverCache.decode(data, key: key) else { return }
            image = loaded
        }
        .publishesCover(shown)
        .accessibilityHidden(true)
    }

    private func thumbnail(_ image: UIImage?) -> some View {
        let tile = ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }
        return Group {
            if fills { tile } else { tile.clipShape(RoundedRectangle(cornerRadius: Theme.thumbRadius, style: .continuous)) }
        }
    }
}

private struct KavitaReading: Identifiable {
    let id = UUID()
    let session: KavitaSession
    let ids: KavitaIDs
    let stream: OPDSStream
    let start: Int
}

struct OPDSBookView: View {
    let book: OPDSBook
    /// Saves the series the chapter belongs to in the Library, when the page was opened from one; run before a download.
    var keepSeries: (() -> Void)?
    @Environment(ImportController.self) private var importer
    @Environment(Trackers.self) private var trackingController
    @Environment(DownloadQueue.self) private var downloads
    @Environment(\.modelContext) private var modelContext
    @Query private var comics: [ComicRecord]
    @Query private var servers: [ServerRecord]
    @State private var opening = false
    @State private var reading: KavitaReading?
    @State private var errorMessage: String?
    /// The summary and titles parsed out of the entry's description, once when the page appears.
    @State private var parsed: SeriesDescription?
    @State private var openComic: UUID?

    private var acquisition: OPDSAcquisition? { book.entry.downloadAcquisition }

    /// Kavita streams the pages of anything that is not an EPUB read as a novel.
    private var streams: Bool { book.source.kavita != nil && book.entry.stream != nil && !book.entry.opensAsNovel }

    /// The downloaded copy of an EPUB entry, which Read opens in the novel reader.
    // shortcut: the novel reader keeps its progress locally; Kavita-side progress for EPUBs is not synced.
    private var localNovel: ComicRecord? {
        guard book.entry.opensAsNovel else { return nil }
        let stem = DownloadItem.stem(of: book.entry.title)
        return comics.first { $0.title == stem || $0.title == book.entry.title }
    }

    private var queued: DownloadItem? { acquisition.flatMap { downloads.item($0.url) } }

    private var added: Bool {
        guard let item = queued else {
            return comics.contains { $0.title == DownloadItem.stem(of: book.entry.title) }
        }
        return item.state == .done
    }

    /// `keepSeries` first: opened from a Kavita series page, downloading the chapter saves that series to the Library.
    private func download() {
        keepSeries?()
        downloads.add([book.entry], series: book.series, source: book.source, importer: importer, context: modelContext)
    }

    private var unsupportedReason: String {
        for item in book.entry.acquisitions {
            if case .unsupported(let message) = item.kind { return message }
        }
        return "This entry has no download."
    }

    private var about: SeriesAboutInfo {
        let parsed = self.parsed ?? parse()
        return SeriesAboutInfo(
            title: book.entry.title, author: book.entry.author, sourceName: book.series, summary: parsed.summary,
            alternativeTitles: parsed.alternativeTitles, stats: parsed.stats)
    }

    private func parse() -> SeriesDescription {
        SeriesDescription.parse(book.entry.summary ?? "", title: book.entry.title)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .bottom, spacing: 16) {
                    OPDSThumbnail(url: book.entry.thumbnail, source: book.source, fills: true)
                        .frame(width: 112, height: 168)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.entry.title).font(.title2.weight(.semibold))
                        if let author = book.entry.author {
                            Text(author).font(.subheadline).foregroundStyle(Theme.secondary)
                        }
                        Text(book.series).font(.subheadline).foregroundStyle(Theme.secondary)
                        if !about.headerStats.isEmpty {
                            SeriesHeaderStatsRow(stats: about.headerStats).padding(.top, 2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                SeriesAboutSection(info: about).padding(.horizontal, -Theme.margin)
                    .task { parsed = parse() }
                if case .failed(let message) = queued?.state {
                    Text(message).font(.footnote).foregroundStyle(Theme.destructive)
                }
                if acquisition == nil, book.entry.stream == nil {
                    Text("\(unsupportedReason) Reader can't download this entry.")
                        .foregroundStyle(Theme.secondary)
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 8)
            .padding(.bottom, 140)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if let local = localNovel {
                    Button {
                        openComic = local.id
                    } label: {
                        HStack {
                            Image(systemName: "book.fill")
                            Text("Read")
                        }
                    }
                    .buttonStyle(BookButtonStyle())
                } else if streams, let api = book.source.kavita, let stream = book.entry.stream, let ids = KavitaIDs(streamURL: stream.url) {
                    Button {
                        Task { await read(api, stream, ids) }
                    } label: {
                        HStack {
                            if opening { ProgressView() } else { Image(systemName: "book.fill") }
                            Text("Read")
                        }
                    }
                    .buttonStyle(BookButtonStyle())
                    .disabled(opening)
                }
                if acquisition != nil {
                    Button {
                        download()
                    } label: {
                        HStack {
                            if queued?.state == .downloading { ProgressView() } else if !added { Image(systemName: "arrow.down.circle.fill") }
                            Text(label)
                        }
                    }
                    .buttonStyle(BookButtonStyle(filled: !streams && localNovel == nil))
                    .disabled(added || queued?.state == .waiting || queued?.state == .downloading)
                }
            }
            .padding(.bottom, 12)
        }
        .themedPage()
        .navigationTitle(book.entry.title)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(ReaderCover(comicID: $openComic))
        .fullScreenCover(item: $reading) { item in
            RemoteReaderView(
                cache: item.session.api.cacheKey(chapter: item.ids.chapterId).map { "kavita/" + $0 }, count: item.stream.count, start: item.start, source: book.source,
                pageURL: { item.stream.page($0) },
                save: { try await item.session.save(item.ids, index: $0, count: item.stream.count) },
                finished: { [tracking = trackingController, title = book.entry.title, series = book.series] in
                    Task { await tracking.recordFinished(title: title, series: series) }
                },
                visit: { page in recordVisit(item, page: page) },
                title: book.entry.title, series: book.series,
                modeKey: "opds:\(book.source.id):\(book.feed?.absoluteString ?? book.series)",
                chapterID: String(item.ids.chapterId)
            )
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // shortcut: no chapter number for Kavita, the entry doesn't know its place in the feed; History shows the chapter title instead.
    private func recordVisit(_ item: KavitaReading, page: Int) {
        guard let feed = book.feed, let server = servers.first(where: { $0.id == book.source.id }) else { return }
        SavedSeries.recordRead(
            modelContext, server: server.id, series: server.stored(feed), title: book.series,
            thumbnail: book.entry.thumbnail.map(server.stored), chapter: book.entry.title, number: 0, count: 0, page: page
        )
    }

    /// Opens at the page the server has saved and reports page turns back to it.
    private func read(_ api: KavitaAPI, _ stream: OPDSStream, _ ids: KavitaIDs) async {
        opening = true
        defer { opening = false }
        do {
            let session = try await KavitaSession.open(api, source: book.source)
            // A finished chapter reads back as the page count; open on its last page.
            let start = max(0, min(try await session.startPage(chapter: ids.chapterId), stream.count - 1))
            reading = KavitaReading(session: session, ids: ids, stream: stream, start: start)
        } catch {
            if let reason = LoadFailure.reason(error) { errorMessage = reason }
        }
    }

    private var label: String {
        if added { return "Added to Library" }
        switch queued?.state {
        case .waiting: return downloads.state.isPaused ? "Queued (paused)" : "Queued"
        case .downloading: return "Downloading…"
        default: return "Download"
        }
    }
}

struct AddServerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var saveError: String?
    @State private var name = ""
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var kind = ServerKind.opds

    /// Kavita: the pasted OPDS address split into the server address and the API key.
    private var kavita: (api: KavitaAPI, apiKey: String)? { url.flatMap { KavitaAPI.parse(opdsAddress: $0) } }

    private var url: URL? {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: full), url.host?.isEmpty == false,
              ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    Picker("Type", selection: $kind) {
                        ForEach(ServerKind.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    TextField("Name", text: $name)
                    TextField(kind == .komga ? "Server URL" : kind == .kavita ? "OPDS URL" : "Catalog URL", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    switch kind {
                    case .opds: Text("An OPDS 1.2 or 2.0 address, for example http://192.168.1.5:8080/opds.")
                    case .komga: Text("Your Komga address, for example http://192.168.1.5:25600.")
                    case .kavita: Text("Your Kavita OPDS address from User Settings, with the key at the end. The key is kept in the Keychain.")
                    }
                }
                if kind != .kavita {
                    Section("Sign in (optional)") {
                        TextField("Username", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Password", text: $password)
                    }
                }
            }
            .alert("Can’t add server", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK") { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
            .navigationTitle("Add server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { save() }.disabled(url == nil || (kind == .kavita && kavita == nil))
                }
            }
        }
    }

    private func save() {
        guard var url else { return }
        var secret = password
        var user = username.trimmingCharacters(in: .whitespaces)
        if kind == .kavita {
            guard let found = kavita else { return }
            (url, secret, user) = (found.api.base, found.apiKey, "")
        }
        let title = name.trimmingCharacters(in: .whitespaces)
        let server = ServerRecord(
            name: title.isEmpty ? (url.host ?? "Server") : title,
            urlString: url.absoluteString,
            username: user,
            kind: kind
        )
        // The secret goes in first: Browse reads the Kavita key as soon as the record shows up.
        if (!user.isEmpty || kind == .kavita) && !Keychain.setPassword(secret, for: server.id) {
            saveError = "Couldn’t save the key to the Keychain."
            return
        }
        modelContext.insert(server)
        try? modelContext.save()
        dismiss()
    }
}

struct DownloadRangeSheet: View {
    let count: Int
    let start: (Int, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var from = 1
    @State private var to = 1

    var body: some View {
        NavigationStack {
            ThemedForm {
                Stepper("From: \(from)", value: $from, in: 1...max(count, 1))
                Stepper("To: \(to)", value: $to, in: 1...max(count, 1))
            }
            .navigationTitle("Download range")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Download") {
                        start(from, to)
                        dismiss()
                    }
                }
            }
            .onAppear { to = count }
        }
        .presentationDetents([.medium])
    }
}

/// The Read and Download buttons: the series page's Continue button shape. One accent fill per screen, no glow.
private struct BookButtonStyle: ButtonStyle {
    /// False when Read already holds the screen's one accent fill.
    var filled = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.row.weight(.semibold))
            .padding(.horizontal, 20)
            .frame(minHeight: 50)
            .foregroundStyle(filled ? Theme.onAccent : Theme.label)
            .tint(filled ? Theme.onAccent : Theme.label)
            .background(filled ? Theme.accent : Theme.raised, in: RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.55)
    }
}

/// The titles of every comic in the library, gathered once per redraw (see `invalidate`); chapter rows ask for it
/// hundreds of times per redraw.
@MainActor
final class LibraryTitles {
    private var titles: Set<String>?

    /// Drops the set; the next lookup gathers the titles as they are now.
    func invalidate() { titles = nil }

    func cached(_ comics: [ComicRecord]) -> Set<String> {
        if let titles { return titles }
        let gathered = Set(comics.map(\.title))
        titles = gathered
        return gathered
    }
}
