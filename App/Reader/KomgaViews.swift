import ReaderCore
import SwiftData
import SwiftUI

struct KomgaServer: Hashable {
    var source: ServerSource
    var api: KomgaAPI
    var title: String
}

private struct KomgaSeriesRoute: Hashable {
    var server: KomgaServer
    var library: KomgaLibrary
}

struct KomgaBooksRoute: Hashable {
    var server: KomgaServer
    var series: KomgaSeries
    /// Pushed from History: open the Continue chapter as soon as the page has loaded.
    var resumes = false
}

struct KomgaLatestRoute: Hashable {
    var server: KomgaServer
}

extension View {
    func komgaDestinations() -> some View {
        navigationDestination(for: KomgaServer.self) { KomgaLibrariesView(server: $0) }
            .navigationDestination(for: KomgaSeriesRoute.self) { route in
                KomgaList(
                    title: route.library.name, source: route.server.source,
                    url: { route.server.api.series(library: route.library.id, page: $0) }
                ) { seriesRow($0, server: route.server) }
            }
            .navigationDestination(for: KomgaLatestRoute.self) { KomgaLatestView(server: $0.server) }
            .navigationDestination(for: KomgaBooksRoute.self) { KomgaBooksView(route: $0) }
    }
}

/// A Komga server's newest series.
struct KomgaLatestView: View {
    let server: KomgaServer

    var body: some View {
        KomgaList(title: "Latest", source: server.source, url: { server.api.latestSeries(page: $0) }) { seriesRow($0, server: server) }
    }
}

private func seriesRow(_ series: KomgaSeries, server: KomgaServer) -> some View {
    NavigationLink(value: KomgaBooksRoute(server: server, series: series)) {
        KomgaRow(
            thumbnail: server.api.seriesThumbnail(series.id), source: server.source,
            title: series.title, subtitle: "\(series.booksCount) \(series.booksCount == 1 ? "book" : "books")"
        )
    }
}

func komgaGet<T: Decodable>(_ url: URL?, source: ServerSource) async throws -> T {
    guard let url else { throw ServerError.network("The server sent an invalid link.") }
    let data = try await ServerClient.data(url, source: source)
    do {
        return try JSONDecoder().decode(T.self, from: data)
    } catch {
        throw ServerError.network("This doesn’t look like a Komga server.")
    }
}

private struct KomgaRow: View {
    let thumbnail: URL?
    let source: ServerSource
    let title: String
    let subtitle: String
    var done = false

    var body: some View {
        HStack(spacing: 12) {
            OPDSThumbnail(url: thumbnail, source: source).frame(width: 44, height: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(2)
                Text(subtitle).font(.subheadline).foregroundStyle(Theme.secondary)
            }
            if done {
                Spacer()
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.secondary).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct KomgaLibrariesView: View {
    let server: KomgaServer
    @State private var libraries: [KomgaLibrary] = []
    @State private var loaded = false
    @State private var errorMessage: String?

    var body: some View {
        List(libraries) { library in
            NavigationLink(value: KomgaSeriesRoute(server: server, library: library)) {
                Label(library.name, systemImage: "books.vertical")
            }
            .listRowBackground(Theme.groupedRow)
        }
        .themedList()
        .overlay {
            if !loaded {
                ProgressView()
            } else if libraries.isEmpty && errorMessage == nil {
                ContentUnavailableView("No libraries", systemImage: "books.vertical")
            }
        }
        .navigationTitle(server.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                libraries = try await komgaGet(server.api.libraries, source: server.source)
            } catch {
                errorMessage = LoadFailure.reason(error)
            }
            loaded = true
        }
        .komgaAlert($errorMessage)
    }
}

/// A server list that loads page by page. `reload` re-fetches everything loaded so far when it changes.
private struct KomgaList<Item: Codable & Hashable & Identifiable & Sendable, Row: View>: View {
    let title: String
    let source: ServerSource
    var reload = 0
    let url: (Int) -> URL?
    @ViewBuilder let row: (Item) -> Row

    @State private var items: [Item] = []
    @State private var pages = 0
    @State private var last = false
    @State private var loading = false
    @State private var errorMessage: String?

    var body: some View {
        ThemedList {
            ForEach(items) { row($0) }
            if !last && !items.isEmpty {
                ProgressView().frame(maxWidth: .infinity).onAppear { Task { await fetch(from: pages, count: 1) } }
            }
        }
        .overlay {
            if loading && items.isEmpty {
                ProgressView()
            } else if last && items.isEmpty && errorMessage == nil {
                ContentUnavailableView("Nothing here", systemImage: "books.vertical")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: reload) { await fetch(from: 0, count: max(1, pages)) }
        .komgaAlert($errorMessage)
    }

    private func fetch(from start: Int, count: Int) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            var all = start == 0 ? [] : items
            var done = false
            for page in start..<(start + count) {
                let result: KomgaPage<Item> = try await komgaGet(url(page), source: source)
                all += result.content
                pages = page + 1
                done = result.last
                if done { break }
            }
            items = all
            last = done
        } catch {
            guard let reason = LoadFailure.reason(error) else { return } // a replaced load: the next one carries on
            last = true
            errorMessage = reason
        }
    }
}

struct KomgaBooksView: View {
    let route: KomgaBooksRoute
    @State private var books: [KomgaBook] = []
    @State private var loaded = false
    @State private var newestFirst = false
    @State private var errorMessage: String?
    @State private var reading: KomgaBook?
    /// The chapter on screen. Kept separate from `reading` so changing it does not dismiss the cover.
    @State private var readingChapter: KomgaBook?
    @State private var chapterShift: ChapterMotion?
    /// The 0-based page the reader last saved per book. `books` keeps the series screen's progress until the next
    /// reload, so a chapter reopened with ‹ › reads this first. Dropped once `load` brings fresh progress.
    /// A plain class: it is written each time the reader syncs a page, and only read when a reader opens, so writing
    /// it must not redraw this screen (and the reader on top of it) every second while reading.
    @State private var lastPage = KomgaLastPages()
    @Namespace private var zoom
    @State private var reload = 0
    @State private var similar: [KomgaSeries] = []
    @State private var openComic: UUID?
    @State private var tracking = false
    /// The series fetched with metadata when the route (a Library row) came without it.
    @State private var fetched: KomgaSeries?
    /// The summary and titles parsed out of the series description, once per load.
    @State private var parsed: SeriesDescription?
    @Environment(Trackers.self) private var trackingController
    @Environment(DownloadQueue.self) private var downloads
    @Environment(ImportController.self) private var importer
    @Environment(\.modelContext) private var modelContext
    /// The downloaded books filed under this series' title.
    @Query private var comics: [ComicRecord]
    /// This series' stored entries.
    @Query private var savedSeries: [SavedSeries]
    /// This server's new-chapter records.
    @Query private var updates: [UpdateRecord]
    @State private var browser: BrowserRequest?

    /// The queries hold this series and server only, so opening the page never fetches the whole library, and saves
    /// elsewhere in the library do not refetch it.
    init(route: KomgaBooksRoute) {
        self.route = route
        let title: String? = route.series.title
        _comics = Query(filter: #Predicate<ComicRecord> { $0.seriesName == title })
        let seriesID = route.series.id
        _savedSeries = Query(filter: #Predicate<SavedSeries> { $0.seriesID == seriesID })
        let serverID: UUID? = route.server.source.id
        _updates = Query(filter: #Predicate<UpdateRecord> { $0.serverID == serverID })
    }

    private var saved: SavedSeries? { savedSeries.first { $0.serverID == route.server.source.id && $0.seriesID == route.series.id } }

    private var komgaChapterLinks: [ReaderChapterLink] {
        let oldestFirst = SeriesChapterOrder.readingOrder(
            books, storedNewestFirst: SeriesDetailCapabilities.komga.storedNewestFirst
        )
        return oldestFirst.map { book in
            let local = seriesComics[DownloadItem.stem(of: book.title)]
            return ReaderChapterLink(
                id: book.id, title: book.title, pageCount: book.media.pagesCount, dateText: nil,
                downloaded: local != nil,
                coverURL: local.flatMap { LibraryFiles.pageURL(id: $0.id, file: $0.coverFileName) }
            )
        }
    }

    /// Library comics of this series, by title: how a chapter is matched to what the queue imported.
    private var seriesComics: [String: ComicRecord] {
        Dictionary(comics.filter { $0.seriesName == route.series.title }.map { ($0.title, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private var resumeTarget: SeriesResumeTarget? {
        SeriesResume.target(
            in: books, storedNewestFirst: SeriesDetailCapabilities.komga.storedNewestFirst,
            readAgain: SeriesDetailCapabilities.komga.readAgainWhenFinished
        )
    }

    var body: some View {
        let server = route.server
        let shown = SeriesChapterOrder.displayed(
            books, storedNewestFirst: SeriesDetailCapabilities.komga.storedNewestFirst, showNewestFirst: newestFirst
        )
        let resumeBook = resumeTarget.flatMap { target in books.first { $0.id == target.id } }
        let longPress: (() -> Void)? = SeriesDetailCapabilities.komga.libraryLongPress ? { toggleSaved() } : nil
        let library = seriesComics
        let newKeys = newChapterKeys
        let readingOrder = SeriesChapterOrder.readingOrder(books, storedNewestFirst: SeriesDetailCapabilities.komga.storedNewestFirst)
            .map { SeriesChapterState(id: $0.id, read: $0.seriesReadState) }
        SeriesDetailView(
            title: series.title,
            author: series.authorText,
            meta: [series.statusText, route.server.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
            about: about,
            chapters: shown.map { book in
                let previous = SeriesMarkRead.previous(of: book.id, in: readingOrder)
                return SeriesChapterItem(
                    id: book.id,
                    title: book.title,
                    read: book.seriesReadState,
                    progress: book.seriesReadState == .inProgress ? book.statusText : nil,
                    isNew: book.seriesReadState == .unread && newKeys.contains("\(route.server.source.id.uuidString)/komga/\(book.id)"),
                    download: downloadState(book, library: library),
                    open: { open(book) },
                    markRead: book.seriesReadState == .read ? nil : { markRead([book.id]) },
                    markPreviousRead: previous.isEmpty ? nil : { markRead(previous) }
                )
            },
            heading: SeriesDetailCopy.heading(count: books.count),
            showsChapters: true,
            sort: SeriesDetailCapabilities.komga.sort
                ? SeriesSortControl(newestFirst: newestFirst) { newestFirst = $0 } : nil,
            resume: resumeBook.map { book in
                let label = SeriesContinueLabel.text(verb: resumeTarget?.verb ?? .resume, chapterTitle: book.title)
                return SeriesResumeControl(title: label, accessibilityLabel: "\(label) \(book.title)") { open(book) }
            },
            library: SeriesLibraryControl(
                inLibrary: saved?.inLibrary == true,
                hint: SeriesDetailCopy.libraryHint(inLibrary: saved?.inLibrary == true),
                haptics: false,
                action: toggleSaved,
                longPress: longPress
            ),
            tracking: SeriesTrackingControl(linked: trackingController.isLinked(series: route.series.title)) { tracking = true },
            download: SeriesDetailCapabilities.komga.downloads ? downloadControl : nil,
            more: SeriesMoreMenu(
                share: SeriesDetailCapabilities.komga.share
                    ? SeriesShareControl(title: route.series.title, url: route.server.api.seriesPage(route.series.id)) : nil,
                openInWebView: route.server.api.seriesPage(route.series.id).map { url -> () -> Void in
                    { browser = BrowserRequest(url: url, packageID: "komga:\(route.server.source.id.uuidString)") }
                },
                migrateName: route.series.title,
                categories: SeriesCategoriesTarget(seriesName: route.series.title, saved: saved)
            ),
            isLoading: !loaded,
            isEmpty: loaded && books.isEmpty && errorMessage == nil,
            cover: AnyView(OPDSThumbnail(url: route.server.api.seriesThumbnail(series.id), source: route.server.source, fills: true)),
            footer: AnyView(moreLikeThis),
            zoom: zoom,
            readerChapterID: (readingChapter ?? reading)?.id,
            autoResume: route.resumes,
            // A pull asks the server again for the series as well as its books.
            refresh: { await load(refetchSeries: true) }
        )
        .navigationTitle(route.series.title)
        .navigationBarTitleDisplayMode(.inline)
        .inAppBrowser($browser) {}
        .modifier(ReaderCover(comicID: $openComic))
        // shortcut: Komga series carry no content type yet, so the sheet always searches manga.
        .sheet(isPresented: $tracking) { TrackingSheet(series: route.series.title, novel: false) }
        .task(id: reload) { await load() }
        .komgaAlert($errorMessage)
        .fullScreenCover(item: $reading, onDismiss: { reload += 1; readingChapter = nil; chapterShift = nil }) { original in
            let book = readingChapter ?? original
            RemoteReaderView(
                cache: server.api.cacheKey(book: book.id).map { "komga/" + $0 }, count: book.media.pagesCount, start: lastPage.pages[book.id] ?? book.startIndex, source: server.source,
                pageURL: { [api = server.api, id = book.id] in api.page(book: id, number: $0 + 1) },
                save: { [api = server.api, id = book.id, count = book.media.pagesCount, source = server.source] index in
                    lastPage.pages[id] = index
                    guard let url = api.readProgress(book: id) else { return }
                    try await ServerClient.send(
                        url, method: "PATCH",
                        body: KomgaAPI.progressBody(index: index, count: count), source: source
                    )
                },
                finished: { [tracking = trackingController, title = book.title, series = route.series.title] in
                    Task { await tracking.recordFinished(title: title, series: series) }
                },
                visit: { [book] page in recordVisit(book, page: page) },
                title: book.title, series: route.series.title, modeKey: "komga:\(server.source.id):\(route.series.id)",
                hints: series.readingHints,
                chapters: komgaChapterLinks, chapterID: book.id,
                onOpenChapter: { id, motion in
                    guard let next = books.first(where: { $0.id == id }) else { return }
                    chapterShift = motion
                    readingChapter = next
                },
                arriving: chapterShift != nil, arrivalMotion: chapterShift ?? .forward
            )
            .id(book.id)
            .readerZoom(in: zoom)
        }
    }

    /// An EPUB has no pages to stream: a downloaded copy opens in the novel reader, otherwise it is fetched first.
    private func open(_ book: KomgaBook) {
        if book.isEPUB {
            if let local = seriesComics[DownloadItem.stem(of: book.title)] {
                openComic = local.id
            } else {
                download([book])
            }
            return
        }
        reading = book
    }

    /// Streaming leaves a History entry on the series record, created as not-in-library when needed.
    private func recordVisit(_ book: KomgaBook, page: Int) {
        SavedSeries.recordRead(
            modelContext, server: route.server.source.id, series: route.series.id, title: route.series.title,
            thumbnail: route.server.api.seriesThumbnail(route.series.id)?.absoluteString, chapter: book.title,
            number: ChapterProgress.number(of: book.id, in: books.map(\.id)), count: books.count, page: page
        )
    }

    /// The bookmark saves or unsaves the series only; a series that has been read stays behind for History.
    private func toggleSaved() {
        guard let saved, saved.inLibrary else { return addToLibrary() }
        if saved.lastReadAt == nil { modelContext.delete(saved) } else { saved.inLibrary = false }
        try? modelContext.save()
    }

    private func addToLibrary() {
        SavedSeries.addServerSeries(
            modelContext, server: route.server.source.id, series: route.series.id, title: route.series.title,
            thumbnail: route.server.api.seriesThumbnail(route.series.id)?.absoluteString,
            chapterCount: books.count, alternativeTitles: about.alternativeTitles
        )
    }

    private func status(of book: KomgaBook, library: [String: ComicRecord]) -> ChapterDownloadStatus {
        let item = route.server.api.file(book: book.id).flatMap { downloads.item($0) }
        // A dictionary lookup, not a set of the whole library built again for every chapter row.
        let stem = DownloadItem.stem(of: book.title)
        return DownloadQueueState.status(of: item, stem: stem, library: library[stem] == nil ? [] : [stem])
    }

    private func downloadState(_ book: KomgaBook, library: [String: ComicRecord]) -> SeriesChapterDownload {
        let stem = DownloadItem.stem(of: book.title)
        let status = status(of: book, library: library)
        switch SeriesDownloadOffer.offer(sourceDownloads: SeriesDetailCapabilities.komga.downloads, canFetch: true, status: status) {
        case .hidden:
            return .unavailable
        case .ready:
            return .ready { download([book]) }
        case .busy:
            return .busy
        case .done:
            return .done(open: library[stem].map { comic -> () -> Void in { openComic = comic.id } })
        }
    }

    /// Downloading a chapter keeps its series: one not in the Library is saved there first.
    private func download(_ books: [KomgaBook]) {
        guard !books.isEmpty else { return }
        if saved?.inLibrary != true { addToLibrary() }
        downloads.add(books, series: route.series.title, api: route.server.api, source: route.server.source,
                      importer: importer, context: modelContext)
    }

    /// Next 1, 5 and 10, All unread and All count over the books in reading order; each fetches the ones not on the device yet.
    private var downloadControl: SeriesDownloadControl {
        let library = seriesComics
        let ordered = SeriesChapterOrder.readingOrder(books, storedNewestFirst: SeriesDetailCapabilities.komga.storedNewestFirst)
        let candidates = ordered.map {
            SeriesDownloadCandidate(id: $0.id, read: $0.seriesReadState, status: status(of: $0, library: library))
        }
        return SeriesDownloadControl(rows: SeriesDownloadPick.availability(in: candidates)) { scope in
            let ids = Set(SeriesDownloadPick.ids(scope, in: candidates))
            download(ordered.filter { ids.contains($0.id) })
        }
    }

    /// Update keys ("<server>/komga/<book>", as `ChapterAlerts` writes them) of the books found after the series was followed. Built once per render.
    private var newChapterKeys: Set<String> {
        Set(updates.lazy.filter { $0.serverID == route.server.source.id }.map(\.key))
    }

    /// Marks each book complete on the server, as reaching its last page would, then reloads the list.
    private func markRead(_ ids: [String]) {
        let targets = books.filter { ids.contains($0.id) }
        Task {
            do {
                for book in targets {
                    guard let url = route.server.api.readProgress(book: book.id) else { continue }
                    let count = book.media.pagesCount
                    try await ServerClient.send(
                        url, method: "PATCH",
                        body: KomgaAPI.progressBody(index: max(0, count - 1), count: count), source: route.server.source
                    )
                }
            } catch {
                errorMessage = LoadFailure.reason(error)
            }
            reload += 1
        }
    }

    private var series: KomgaSeries { fetched ?? route.series }

    private var about: SeriesAboutInfo {
        let series = series
        let parsed = self.parsed ?? Self.parse(series)
        return SeriesAboutInfo(
            title: series.title, author: series.authorText, status: series.statusText, sourceName: route.server.title,
            genres: series.genreChips, summary: parsed.summary, alternativeTitles: parsed.alternativeTitles, stats: parsed.stats)
    }

    private static func parse(_ series: KomgaSeries) -> SeriesDescription {
        SeriesDescription.parse(series.metadata?.summary ?? "", title: series.title, extraTitles: series.alternateTitleList)
    }

    @ViewBuilder
    private var moreLikeThis: some View {
        if !similar.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("More like this").font(Theme.sectionHeader).padding(.horizontal, Theme.margin)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(similar) { series in
                            NavigationLink(value: KomgaBooksRoute(server: route.server, series: series)) {
                                VStack(alignment: .leading, spacing: 8) {
                                    OPDSThumbnail(url: route.server.api.seriesThumbnail(series.id), source: route.server.source)
                                        .frame(width: 110, height: 165)
                                        .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
                                    Text(series.title).font(.footnote).lineLimit(2).multilineTextAlignment(.leading)
                                        .frame(width: 110, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(series.title)
                        }
                    }
                    .padding(.horizontal, Theme.margin)
                }
            }
            .padding(.top, Theme.sectionGap)
        }
    }

    /// A failure just leaves the shelf hidden.
    // shortcut: only the server's first 200 series are compared, upgrade to Komga's genre filter if libraries outgrow that.
    private func loadSimilar() async {
        guard let page: KomgaPage<KomgaSeries> = try? await komgaGet(route.server.api.someSeries, source: route.server.source) else { return }
        similar = route.series.similar(in: page.content)
    }

    private func load(refetchSeries: Bool = false) async {
        // The list as last loaded shows at once, without the spinner, while the server is asked again behind it.
        let (server, seriesID) = (route.server.source.id, route.series.id)
        if books.isEmpty, let kept = await KomgaSeriesSnapshot.read(server: server, series: seriesID), books.isEmpty {
            if route.series.metadata == nil, fetched == nil { fetched = kept.series }
            parsed = Self.parse(series)
            books = kept.books
            loaded = true
        }
        do {
            if route.series.metadata == nil || refetchSeries,
               let answer: KomgaSeries = try? await komgaGet(route.server.api.series(id: route.series.id), source: route.server.source) {
                fetched = answer
            }
            parsed = Self.parse(series)
            let all = try await komgaBooks(route)
            books = all
            lastPage.pages = [:]
            // A Library row carries no metadata; without the server's answer the stored titles stay as they are.
            if let saved, series.metadata != nil, saved.alternativeTitles != about.alternativeTitles {
                saved.alternativeTitles = about.alternativeTitles
            }
            // The Library card counts chapters from the entry, so new chapters show there too. The page shows them,
            // so none of them is new on the card any more.
            if let saved, !all.isEmpty {
                let counted = saved.chapterCount != all.count
                if counted { saved.chapterCount = all.count }
                if saved.markChaptersSeen() || counted { try? modelContext.save() }
            }
            let kept = KomgaSeriesSnapshot(series: fetched, books: all)
            Task.detached(priority: .utility) { kept.save(server: server, series: seriesID) }
        } catch {
            errorMessage = LoadFailure.reason(error)
        }
        loaded = true
        // Off the open path: the shelf asks for 200 series, so it waits until the chapters are in.
        if similar.isEmpty { await loadSimilar() }
    }
}

/// A Komga series page as last loaded (the series when its route came without metadata, and the books), so it shows at
/// once the next time while the server is asked again. Under Caches: if the system clears it, the page just loads.
struct KomgaSeriesSnapshot: Codable, Sendable {
    var series: KomgaSeries?
    var books: [KomgaBook]

    /// Nil for an id that isn't safe in a file name.
    private static func file(server: UUID, series: String) -> URL? {
        guard KomgaAPI.isValidID(series) else { return nil }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KomgaSeries", isDirectory: true)
            .appendingPathComponent("\(server.uuidString)-\(series).json", isDirectory: false)
    }

    /// Reads and decodes off the main thread.
    static func read(server: UUID, series: String) async -> KomgaSeriesSnapshot? {
        guard let saved = Self.file(server: server, series: series), let data = try? Data(contentsOf: saved) else { return nil }
        return try? JSONDecoder().decode(KomgaSeriesSnapshot.self, from: data)
    }

    func save(server: UUID, series: String) {
        guard let file = Self.file(server: server, series: series), let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}

/// Streams the pages of a server book or source chapter into the caches folder, opens at `start` and reports page turns through `save`.
/// Reads like the library reader: the same tap zones turn the page or open the menu, and the bars start hidden.
/// Reading mode and display settings picked here are kept for the series under `modeKey`, or for this opening when there is no key.
/// Otherwise the Settings defaults apply.
struct RemoteReaderView: View {
    /// Folder below the caches directory; nil when the server sent an id that is not safe to use in a path.
    let cache: String?
    let count: Int
    let start: Int
    /// Bytes of a 0-based page.
    let fetch: (Int) async throws -> Data
    /// Pages downloaded at once. A server takes several; an extension's engine handles one request at a time.
    let parallel: Int
    let save: (Int) async throws -> Void
    /// Called each time the reader reaches the last page.
    let finished: () -> Void
    /// Called with the 0-based page on open, at the end of the chapter, on close or a chapter swap, and when the app
    /// leaves the foreground: not on each turn, since a save redraws every list behind the reader.
    let visit: (Int) -> Void
    let errorTitle: String
    /// Shown in the title capsule as "series / chapter"; nothing when nil.
    let title: String?
    let series: String?
    /// The reading mode picked here is kept under this key; nil starts from the default every time.
    let modeKey: String?
    /// What the series says about how it is read (genres, language, a stated direction), for the automatic mode.
    let hints: SeriesReadingHints
    /// Series chapters in any order. Empty means this opening is the only chapter.
    var chapters: [ReaderChapterLink] = []
    var chapterID: String = ""
    /// True when finishing a chapter should mark it read and sync tracking, as the last page already does.
    var recordsRead: Bool = true
    /// False for a source with no tracking, so the end card does not say finishing was synced to it.
    var syncsTracking: Bool = true
    var onOpenChapter: (String, ChapterMotion) async throws -> Void = { _, _ in }
    /// Told the next chapter's id once, a few pages from the end, so its opening can be fetched while this chapter is
    /// still being read and the next one shows at once.
    var preloadChapter: (String) -> Void = { _ in }
    @State private var preloaded = false
    /// True when this view was created to replace another chapter. The pages then slide in once `open` shows them.
    var arriving: Bool = false
    var arrivalMotion: ChapterMotion = .forward
    @State private var edge: ChapterEdge?
    @State private var notedFinish = false
    /// A chapter swap is loading. Taps on ‹ › meanwhile would start a second load.
    @State private var switching = false
    @State private var chapterCache = ChapterLinkCache()
    @State private var chapterPresented = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage(ReaderDisplaySettings.backgroundKey) private var backgroundRaw = ReaderBackground.black.rawValue
    /// Read so the pages redraw when the Custom color changes.
    @AppStorage(ReaderBackground.customColorKey) private var customBackground = ReaderBackground.defaultCustomHex
    /// Not `@AppStorage`: the slider moves it many times a second, and only the dimming should redraw for that.
    private let brightness = ReaderBrightness.shared
    @AppStorage(ReaderDisplaySettings.keepAwakeKey) private var keepAwake = true
    @AppStorage(ReaderDisplaySettings.spreadsKey) private var spreads = true
    @AppStorage(NightLight.enabledKey) private var nightLight = false
    @AppStorage(NightLight.warmthKey) private var warmth = NightLight.defaultWarmth
    @AppStorage(ReaderScale.key) private var scaleRaw = ReaderScale.fitScreen.rawValue
    @AppStorage(PageLayoutSettings.cropBordersKey) private var cropDefault = false
    @AppStorage(PageJoin.enabledKey) private var joinPages = true
    @Environment(\.scenePhase) private var scenePhase
    /// Display overrides for this series. Nil fields use the Settings defaults. Unsaved when `modeKey` is nil.
    @State private var settings: ReaderSessionSettings
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(ReaderTapHint.seenKey) private var tapHintSeen = false
    @State private var urls: [URL] = []
    /// Pages that are in the cache, and the sizes of those whose header was readable.
    @State private var have: Set<Int> = []
    /// Downloaded pages held back for one in front of them, kept here so a page turn can let them through.
    @State private var arrivals = PageArrivals()
    @State private var sizes: [Int: PixelSize] = [:]
    @State private var mode = ReadingMode.ltr
    /// The mode was guessed from fewer than three page shapes, and nobody has picked one since.
    @State private var guessingMode = false
    /// Why the automatic mode is the one showing, for the Reading sheet. Nil once a mode is picked or saved.
    @State private var autoExplanation: String?
    /// Hidden when the chapter opens. A center tap shows the bars. The loading cover keeps its own close button.
    @State private var chrome = false
    @State private var showDisplay = false
    @State private var seekToken = 0
    @State private var page = 0
    @State private var sent = -1
    /// The page last handed to `visit`. Callers save it to the store, and a save redraws every list behind the reader
    /// (a series page walks its whole chapter list, and the reader is rebuilt from it). So the place is handed over on
    /// opening, at the end of the chapter, on close or a chapter swap, and when the app leaves the foreground; the
    /// server alone hears about each page once the pages settle.
    @State private var visited = -1
    @State private var syncTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var downloadError: String?
    @State private var botCheckURL: URL?
    @State private var botCheckPackage = ""
    @State private var browser: BrowserRequest?

    init(
        cache: String?, count: Int, start: Int, parallel: Int = 1,
        fetch: @escaping (Int) async throws -> Data, save: @escaping (Int) async throws -> Void,
        finished: @escaping () -> Void = {}, visit: @escaping (Int) -> Void = { _ in }, errorTitle: String = "Couldn't load from server",
        title: String? = nil, series: String? = nil, modeKey: String? = nil, hints: SeriesReadingHints = .none,
        chapters: [ReaderChapterLink] = [], chapterID: String = "", recordsRead: Bool = true, syncsTracking: Bool = true,
        onOpenChapter: @escaping (String, ChapterMotion) async throws -> Void = { _, _ in },
        preloadChapter: @escaping (String) -> Void = { _ in },
        arriving: Bool = false, arrivalMotion: ChapterMotion = .forward
    ) {
        self.cache = cache
        self.count = count
        self.start = start
        self.parallel = max(1, parallel)
        self.fetch = fetch
        self.save = save
        self.finished = finished
        self.visit = visit
        self.errorTitle = errorTitle
        self.title = title
        self.series = series
        self.modeKey = modeKey
        self.hints = hints
        self.chapters = chapters
        self.chapterID = chapterID.isEmpty ? (cache ?? title ?? "") : chapterID
        self.recordsRead = recordsRead
        self.syncsTracking = syncsTracking
        self.onOpenChapter = onOpenChapter
        self.preloadChapter = preloadChapter
        self.arriving = arriving
        self.arrivalMotion = arrivalMotion
        _settings = State(initialValue: modeKey.map { ReaderSessionSettings.load(from: .standard, scope: $0) } ?? ReaderSessionSettings())
        _chapterPresented = State(initialValue: !arriving)
    }

    /// A server book: `pageURL` gives the 0-based page's address, fetched with the server's credentials.
    init(
        cache: String?, count: Int, start: Int, source: ServerSource, pageURL: @escaping (Int) -> URL?,
        save: @escaping (Int) async throws -> Void, finished: @escaping () -> Void = {}, visit: @escaping (Int) -> Void = { _ in },
        title: String? = nil, series: String? = nil, modeKey: String? = nil, hints: SeriesReadingHints = .none,
        chapters: [ReaderChapterLink] = [], chapterID: String = "", recordsRead: Bool = true,
        onOpenChapter: @escaping (String, ChapterMotion) async throws -> Void = { _, _ in },
        arriving: Bool = false, arrivalMotion: ChapterMotion = .forward
    ) {
        self.init(cache: cache, count: count, start: start, parallel: 4, fetch: { index in
            guard let url = pageURL(index) else { throw ServerError.network("Invalid page link.") }
            // The reader keeps each page in its own folder, so pages stay out of the saved answers.
            return try await ServerClient.data(url, source: source, cache: .none)
        }, save: save, finished: finished, visit: visit, title: title, series: series, modeKey: modeKey, hints: hints,
           chapters: chapters, chapterID: chapterID, recordsRead: recordsRead, onOpenChapter: onOpenChapter,
           arriving: arriving, arrivalMotion: arrivalMotion)
    }

    /// How many pages before the last one the next chapter is handed to `preloadChapter`.
    static let preloadDistance = 3

    /// Where the 0-based page of the book in cache folder `cache` is kept. A page put there beforehand shows without
    /// a download.
    static func pageFile(cache: String, index: Int) -> URL {
        cacheFolder(cache).appendingPathComponent(pageFileName(index))
    }

    private static func cacheFolder(_ cache: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(cache, isDirectory: true)
    }

    private static func pageFileName(_ index: Int) -> String { String(format: "%05d", index + 1) }

    /// UserDefaults key for the reading mode of a streamed series.
    static func modeDefaultsKey(_ modeKey: String) -> String { "readingMode:" + modeKey }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                background.color.ignoresSafeArea()
                Group {
                    if urls.isEmpty {
                        ProgressView().tint(background.foreground).frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilityLabel("Opening book")
                    } else {
                        // Only the pages slide: the bar buttons stay inside the safe area, off the status bar.
                        reader(size: geo.size)
                            .chapterArrival(presented: chapterPresented, motion: arrivalMotion, vertical: mode.isVertical, rtl: mode == .rtl)
                            .ignoresSafeArea()
                        ReaderDimming(brightness: brightness)
                        if chrome {
                            chromeOverlay(safeArea: geo.safeAreaInsets, size: geo.size).transition(.opacity)
                        } else {
                            ReaderPagePill(page: page, count: count, title: edge == nil ? pageCounter(geo.size) : "Chapter end")
                        }
                    }
                    if !tapHintSeen {
                        ReaderTapZoneHint(mode: mode) { tapHintSeen = true }
                            .transition(.opacity)
                    }
                }
                if let downloadError {
                    VStack(spacing: 8) {
                        Text(downloadError).font(.subheadline).multilineTextAlignment(.center)
                        Button("Try again") { self.downloadError = nil; Task { await open() } }.accentButton()
                    }
                    .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                if let url = botCheckURL {
                    SourceLoadFailure(error: .botCheck(url: url, packageID: botCheckPackage), prominent: urls.isEmpty, retry: {
                        botCheckURL = nil
                        Task { await open() }
                    }, browse: { browser = BrowserRequest(url: $0, packageID: botCheckPackage) })
                    .padding(urls.isEmpty ? 0 : 16)
                    .background {
                        if !urls.isEmpty {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.regularMaterial)
                        }
                    }
                    .padding(urls.isEmpty ? 0 : 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: urls.isEmpty ? .center : .bottom)
                    .environment(\.colorScheme, .dark)
                }
                if urls.isEmpty {
                    ChromeIconButton(symbol: "xmark", label: "Close") { close() }
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .environment(\.colorScheme, .dark)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: chrome)
            .animation(.easeInOut(duration: 0.2), value: tapHintSeen)
        }
        .statusBarHidden(!chrome)
        .task { await open() }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = display.keepAwake
            brightness.reload()
        }
        .onChange(of: display.keepAwake) { _, newValue in UIApplication.shared.isIdleTimerDisabled = newValue }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            brightness.save()
            // A chapter swap replaces this view before the delayed progress push runs.
            // Reaching the end hands the last page to `visit` there, so an earlier page paged back to doesn't replace it.
            // A chevron jump leaves notedFinish false, and the page the reader left is what gets saved.
            syncTask?.cancel()
            syncTask = nil
            if !notedFinish || page >= count - 1 {
                recordVisit()
                Task { await push() }
            }
        }
        // Leaving the app skips onDisappear, and a force quit from the app switcher would lose the page not yet handed over.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { brightness.save() }
            guard phase != .active, !notedFinish || page >= count - 1 else { return }
            recordVisit()
        }
        .sheet(isPresented: $showDisplay) {
            ReaderSettingsSheet(
                mode: Binding(get: { mode }, set: { pick in
                    mode = pick
                    guessingMode = false
                    autoExplanation = nil
                    // Only a pick here is kept, so a guessed or default mode still follows the Settings default later.
                    if let modeKey { UserDefaults.standard.set(pick.rawValue, forKey: Self.modeDefaultsKey(modeKey)) }
                }),
                brightness: brightness.binding,
                scale: readerEnumBinding(
                    readerOverrideBinding($settings, scope: modeKey, keyPath: \.scale, fallback: scaleRaw), fallback: ReaderScale.fitScreen
                ),
                background: readerEnumBinding(
                    readerOverrideBinding($settings, scope: modeKey, keyPath: \.background, fallback: backgroundRaw), fallback: ReaderBackground.black
                ),
                cropBorders: readerOverrideBinding($settings, scope: modeKey, keyPath: \.cropBorders, fallback: cropDefault),
                appScheme: colorScheme,
                scopeTitle: modeKey == nil ? nil : seriesName ?? title ?? "this book",
                autoExplanation: autoExplanation,
                bookmarks: chapterID.isEmpty ? [] : RemoteBookmarks.pages(chapterID),
                jump: { goTo($0); showDisplay = false },
                chapters: sequence.ordered,
                currentChapterID: chapterID,
                openChapter: { link, motion in openNeighbor(link.id, motion: motion) }
            )
        }
        .sensoryFeedback(.selection, trigger: mode) { _, _ in hapticsEnabled }
        .modifier(PageHaptic(enabled: hapticsEnabled && !urls.isEmpty, page: page))
        .onChange(of: page) { _, new in
            // A held page shows once the reader turns past the page that held it, without waiting for another download.
            for arrived in arrivals.release(reader: new) {
                if let size = arrived.size { sizes[arrived.index] = size }
                have.insert(arrived.index)
            }
            if !preloaded, new >= count - 1 - Self.preloadDistance, let nextChapter {
                preloaded = true
                preloadChapter(nextChapter.id)
            }
            guard edge == nil else { return }
            // Hands the page to the server once the pages settle.
            scheduleSync()
            if new == urls.count - 1 {
                // `notedFinish` makes close and backgrounding skip the visit, so the end is handed over here.
                recordVisit()
                notedFinish = true
                finished()
            }
        }
        .onChange(of: edge) { _, new in
            if new == .next { noteFinished() }
        }
        .onChange(of: urls) { _, new in
            guard arriving, !new.isEmpty, !chapterPresented else { return }
            DispatchQueue.main.async {
                withAnimation(ChapterMotionStyle.animation(reduceMotion: reduceMotion)) {
                    chapterPresented = true
                }
            }
        }
        .komgaAlert($errorMessage, title: errorTitle, onDismiss: { dismiss() })
        .inAppBrowser($browser) {
            botCheckURL = nil
            Task { await open() }
        }
        .fullScreenReader()
    }

    /// Scale, background and crop borders are the series' choices over the More > Reader defaults.
    /// Brightness and night light are app-wide.
    private var display: ReaderDisplaySettings {
        settings.sheetChoices.display(
            // The dimming reads `brightness` itself; reading it here would redraw the whole reader on every slider step.
            background: backgroundRaw, brightness: 1, keepAwake: keepAwake, spreads: spreads,
            nightLight: nightLight, warmth: warmth, scale: scaleRaw, cropBorders: cropDefault
        )
    }

    /// The series name when it is one, for the top bar and the sheet footer.
    private var seriesName: String? {
        series.flatMap { name -> String? in
            guard !name.isEmpty, name != title else { return nil }
            return name
        }
    }

    private var background: ReaderBackground {
        _ = customBackground
        return ReaderBackground(rawValue: display.background) ?? .black
    }

    @ViewBuilder
    private func reader(size: CGSize) -> some View {
        if mode.isVertical {
            VerticalReader(
                pages: (0..<count).map { StoredPage(file: "", width: sizes[$0]?.width ?? 0, height: sizes[$0]?.height ?? 0) },
                urls: urls.indices.map { have.contains($0) ? urls[$0] : nil },
                page: $page, seekToken: seekToken, background: background.color,
                nightLight: display.nightLight, warmth: display.warmth, paged: mode == .verticalPaged, onCenterTap: { chrome.toggle() },
                chapterEnd: transitionModel,
                onNextChapter: {
                    // The pull reached the chapter end. A top-bar jump does not come through here.
                    noteFinished()
                    if let nextChapter { openNeighbor(nextChapter.id, motion: .forward) }
                }
            )
        } else {
            // Joins follow the page sizes in as pages download; `revision` has slots retry files that were not there yet.
            PagedReader(
                urls: urls, groups: displayGroups, revision: have.count,
                rtl: mode == .rtl, perSlot: readerPerSlot(spreads: display.spreads, size: size),
                box: DecodeBox.paged(
                    width: Double(size.width), height: Double(size.height), displayScale: Double(displayScale),
                    perSlot: readerPerSlot(spreads: display.spreads, size: size),
                    scale: display.readerScale, crop: display.cropBorders
                ),
                background: background.uiColor,
                nightLightOpacity: NightLight.opacity(enabled: display.nightLight, warmth: display.warmth),
                nightLightMultiplies: NightLight.usesMultiply(reduceTransparency: reduceTransparency),
                scale: display.readerScale, crop: display.cropBorders,
                page: $page, onCenterTap: { chrome.toggle() },
                showsPrevious: previousChapter != nil, showsNext: true, transition: transitionModel,
                edge: $edge, onCommit: { side in
                    switch side {
                    case .next: if let nextChapter { openNeighbor(nextChapter.id, motion: .forward) }
                    case .previous: if let previousChapter { openNeighbor(previousChapter.id, motion: .backward) }
                    }
                }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(edge == nil ? "Page \(page + 1) of \(urls.count)" : "Chapter end")
            .accessibilityAction(named: Text("Show controls")) { chrome = true }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: stepPaged(forward: true, perSlot: readerPerSlot(spreads: display.spreads, size: size))
                case .decrement: stepPaged(forward: false, perSlot: readerPerSlot(spreads: display.spreads, size: size))
                default: break
                }
            }
        }
    }

    /// The pages paged reading shows: a page a source cut into pieces is one page again, unless More > Reader turns that
    /// off. A page not downloaded yet has no size and stays on its own until it arrives. Page numbers stay the book's own.
    private var displayGroups: [Range<Int>] {
        joinPages ? PageJoin.groups((0..<count).map { sizes[$0] }) : PageJoin.single(count: count)
    }

    private var chapterLinks: [ReaderChapterLink] {
        if !chapters.isEmpty { return chapters }
        return [ReaderChapterLink(id: chapterID, title: title ?? "", pageCount: count, dateText: nil, downloaded: false, coverURL: nil)]
    }

    private var sequence: ChapterLinkSequence {
        let downloaded = chapters.reduce(0) { $1.downloaded ? $0 + 1 : $0 }
        let key = "\(chapterID)|\(chapters.count)|\(chapters.first?.id ?? "")|\(chapters.last?.id ?? "")|\(downloaded)"
        return chapterCache.sequence(key: key) { chapterLinks }
    }

    private var transitionModel: ChapterTransitionModel {
        ChapterCatalog.model(
            currentTitle: title ?? "", sequence: sequence, currentID: chapterID, tracked: recordsRead, syncsTracking: syncsTracking
        )
    }

    private var previousChapter: ReaderChapterLink? { sequence.previous(of: chapterID) }
    private var nextChapter: ReaderChapterLink? { sequence.next(of: chapterID) }

    /// The full-width top bar under the status bar and the floating control pill 34pt above the bottom edge.
    /// The series is the title and the chapter sits under it; a chapter edge replaces the chapter line.
    /// Only the top and bottom safe areas are covered; in landscape the controls stay off the notch side.
    /// Paged reading shows every source page on screen: "5–6 / 25" on a page a source cut in pieces or on a spread,
    /// so a swipe that moves two pages says so. The total stays the source page count while joins are found.
    /// Vertical reading keeps the source page.
    private func pageCounter(_ size: CGSize) -> String? {
        guard !mode.isVertical, count > 0 else { return nil }
        return PageSlots(groups: displayGroups, perSlot: readerPerSlot(spreads: display.spreads, size: size)).position(of: page).label
    }

    private func chromeOverlay(safeArea: EdgeInsets, size: CGSize) -> some View {
        let edgeNote = title.flatMap {
            ChapterCatalog.subtitle(currentTitle: $0, sequence: sequence, currentID: chapterID, edge: edge)
        }
        let chapter = title.map(ChapterNavigation.displayTitle)
        return VStack(spacing: 0) {
            ReaderTopBar(
                title: seriesName ?? title ?? "",
                subtitle: edgeNote ?? (seriesName == nil ? nil : chapter),
                backSymbol: "xmark",
                backLabel: "Close",
                safeArea: safeArea,
                onBack: { close() }
            )
            .modifier(ChapterJumpActions(
                previous: previousChapter.map { link in { openNeighbor(link.id, motion: .backward) } },
                next: nextChapter.map { link in { openNeighbor(link.id, motion: .forward) } }
            ))
            Spacer()
            if !showDisplay {
                ReaderBottomBar(
                    page: page,
                    count: count,
                    rtl: mode == .rtl,
                    counter: pageCounter(size),
                    bookmark: chapterID.isEmpty ? nil : ReaderBookmarkButton(
                        isOn: { [chapterID, page] in RemoteBookmarks.pages(chapterID).contains(page) },
                        toggle: { [chapterID, page] in RemoteBookmarks.toggle(page: page, chapterID: chapterID) }
                    ),
                    goTo: goTo,
                    previousChapter: previousChapter.map { link in { openNeighbor(link.id, motion: .backward) } },
                    nextChapter: nextChapter.map { link in { openNeighbor(link.id, motion: .forward) } },
                    onSettings: { showDisplay = true }
                )
                    .readerBottomBarPlacement(safeArea: safeArea)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .tint(Theme.accent)
    }

    private func goTo(_ newPage: Int) {
        edge = nil
        page = newPage
        seekToken += 1
    }

    private func stepPaged(forward: Bool, perSlot: Int) {
        if forward {
            if edge == .next {
                if let nextChapter { openNeighbor(nextChapter.id, motion: .forward) }
                return
            }
            if edge == .previous { edge = nil; return }
            let slots = PageSlots(groups: displayGroups, perSlot: perSlot)
            let slot = slots.slot(of: page)
            if slot + 1 < slots.slotCount { goTo(slots.settledPage(slot: slot + 1)) }
            else { edge = .next }
        } else {
            if edge == .previous {
                if let previousChapter { openNeighbor(previousChapter.id, motion: .backward) }
                return
            }
            if edge == .next { edge = nil; return }
            let slots = PageSlots(groups: displayGroups, perSlot: perSlot)
            let slot = slots.slot(of: page)
            if slot > 0 { goTo(slots.settledPage(slot: slot - 1)) }
            else if previousChapter != nil { edge = .previous }
        }
    }

    private func openNeighbor(_ id: String, motion: ChapterMotion) {
        guard id != chapterID, !switching else { return }
        switching = true
        let open = onOpenChapter
        Task {
            defer { switching = false }
            do {
                try await open(id, motion)
            } catch {
                // A replaced load is not a failure. A bot check uses the same in-app browser as page loads.
                guard let reason = LoadFailure.reason(error) else { return }
                if let source = error as? ExternalSourceError, let url = source.checkURL {
                    botCheckURL = url
                    botCheckPackage = source.packageID ?? ""
                    return
                }
                downloadError = reason
            }
        }
    }

    /// Last page, the transition card, or a vertical pull past the end. A chevron keeps the page the reader was on.
    private func noteFinished() {
        guard recordsRead, Privacy.recordsProgress, count > 0, !notedFinish else { return }
        notedFinish = true
        let last = count - 1
        visited = last
        visit(last)
        finished()
        let save = self.save
        Task { try? await save(last) }
    }

    /// The saved mode for the series, else the user's fixed default. Nil leaves it to `detectedMode`.
    private func chosenMode() -> ReadingMode? {
        if let modeKey, let saved = UserDefaults.standard.string(forKey: Self.modeDefaultsKey(modeKey)).flatMap(ReadingMode.init(rawValue:)) {
            return saved
        }
        return UserDefaults.standard.string(forKey: ReadingMode.defaultPreferenceKey).flatMap(ReadingMode.init(rawValue:))
    }

    /// A guess from what the series says about itself and the page shapes known so far. Streamed books always read
    /// left to right before modes existed, so that stays the fallback when nothing names another mode.
    private func detectedMode() -> DetectedReadingMode {
        ReadingMode.detected(hints: hints, pages: Array(sizes.values), fallback: .ltr)
    }

    private func applyDetectedMode() {
        let detected = detectedMode()
        mode = detected.mode
        autoExplanation = detected.explanation
    }

    /// Shows the book once the page it opens on is in. Once: a Retry runs `open` again and must not send the reader
    /// back to the first page.
    private func showIfReady(at first: Int, files: [URL]) {
        guard urls.isEmpty, have.contains(first) else { return }
        if let chosen = chosenMode() {
            mode = chosen
        } else {
            applyDetectedMode()
            // A vertical mode the series states needs no second look at the pages; a paged one gives way to strips.
            guessingMode = hints.declared?.isVertical != true && sizes.count < min(3, count)
        }
        page = first
        sent = first
        visited = first
        urls = files
        visit(first)
    }

    /// Downloads the chapter's pages into the caches folder, showing the book as soon as the page it opens on is in.
    /// Each free download slot takes the next missing page from the reader on (`PageFetchOrder`), so after a jump
    /// that page comes next; `parallel` pages download at once. A page that finishes before one in front of it waits
    /// for it, so pages appear in reading order.
    // shortcut: pages are never evicted, and the folder is left to the system to purge.
    private func open() async {
        guard count > 0 else { return dismiss() }
        // A page count no book has (from a Komga or OPDS server) would make a page list that hangs the app.
        guard let cache, count <= OPDSStream.maxPages else {
            errorMessage = "The server sent an invalid book."
            return
        }
        let folder = Self.cacheFolder(cache)
        let files = (0..<count).map { folder.appendingPathComponent(Self.pageFileName($0)) }
        let first = min(max(0, start), count - 1)
        do {
            // Which pages are already cached, and their sizes, are read off the main thread in one pass: a chapter
            // opened again would otherwise read the front of every page file on the main thread before showing.
            let known = sizes
            let scanned = try await Task.detached(priority: .userInitiated) { () throws -> (Set<Int>, [Int: PixelSize]) in
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var found = Set<Int>()
                var measured: [Int: PixelSize] = [:]
                for index in files.indices where FileManager.default.fileExists(atPath: files[index].path) {
                    found.insert(index)
                    if known[index] == nil, let size = ImageHeader.pixelSize(at: files[index]) { measured[index] = size }
                }
                return (found, measured)
            }.value
            have = scanned.0
            sizes.merge(scanned.1) { old, _ in old }
            showIfReady(at: first, files: files)
            // Each change to `have` or `sizes` redraws the reader, so downloaded pages are shown in small batches.
            var arrived: [(index: Int, size: PixelSize?)] = []
            // A Retry starts over: the run before it ended, and its `defer` showed every page it held.
            arrivals.reset()
            var published = ContinuousClock.now
            func publish() {
                for page in arrived {
                    if let size = page.size { sizes[page.index] = size }
                    have.insert(page.index)
                }
                arrived.removeAll()
                published = .now
                // One page can be a credits page in front of a webtoon strip, so a guess from it is made again once
                // three pages are in, as long as the reader is still on the page it opened on.
                if guessingMode, sizes.count >= min(3, count) {
                    guessingMode = false
                    if page == first { applyDetectedMode() }
                }
            }
            // Pages already downloaded are shown even when a later page fails.
            defer {
                arrived += arrivals.release(reader: nil)
                publish()
            }
            let downloader = PageDownloader(fetch: fetch)
            try await withThrowingTaskGroup(of: (index: Int, size: PixelSize?).self) { group in
                // Pages being downloaded or already downloaded by this run.
                var claimed = Set<Int>()
                var downloaded = 0
                while true {
                    // Picked when a slot frees up, so a page turn meanwhile moves what comes next.
                    while arrivals.inFlight.count < parallel, let index = PageFetchOrder.next(
                        reader: urls.isEmpty ? first : page, count: count, isDone: { have.contains($0) || claimed.contains($0) }
                    ) {
                        claimed.insert(index)
                        arrivals.inFlight.insert(index)
                        let file = files[index]
                        group.addTask { try await downloader.download(index, to: file) }
                    }
                    guard let done = try await group.next() else { break }
                    arrivals.inFlight.remove(done.index)
                    downloaded += 1
                    arrivals.held.append(done)
                    let ready = arrivals.release(reader: urls.isEmpty ? first : page)
                    guard !ready.isEmpty else { continue }
                    arrived += ready
                    // The opening page, the first few, and any page near where the reader is show at once.
                    if urls.isEmpty || downloaded <= 3 || ready.contains(where: { abs($0.index - page) <= 2 })
                        || ContinuousClock.now - published > .milliseconds(400) {
                        publish()
                    }
                    showIfReady(at: first, files: files)
                }
            }
        } catch {
            guard let reason = LoadFailure.reason(error) else { return } // a replaced or dismissed load is not a failure
            if let source = error as? ExternalSourceError, let url = source.checkURL {
                botCheckURL = url
                botCheckPackage = source.packageID ?? ""
                return
            }
            if urls.isEmpty { errorMessage = reason } else { downloadError = "Couldn't download more pages. \(reason)" }
        }
    }

    private func scheduleSync() {
        syncTask?.cancel()
        syncTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await push()
        }
    }

    /// Hands the page on screen to `visit`, once per page.
    private func recordVisit() {
        guard !urls.isEmpty, page != visited else { return }
        visited = page
        visit(page)
    }

    private func push() async {
        guard !urls.isEmpty, page != sent else { return }
        let index = page
        do {
            try await save(index)
            sent = index
        } catch {}
    }

    private func close() {
        syncTask?.cancel()
        Task {
            await push()
            dismiss()
        }
    }
}

/// The page the Komga reader last synced per book, until the series screen next loads progress from the server.
@MainActor
private final class KomgaLastPages {
    var pages: [String: Int] = [:]
}

/// The pages of a `RemoteReaderView` download run that are downloading, and those downloaded but not yet shown because
/// a page in front of them is still on its way. A class, so filling it doesn't redraw the reader.
@MainActor
private final class PageArrivals {
    var inFlight = Set<Int>()
    var held: [(index: Int, size: PixelSize?)] = []

    func reset() {
        inFlight.removeAll()
        held.removeAll()
    }

    /// Takes the held pages that may show with the reader on `reader` (`PageFetchOrder.mayShow`); every one when nil.
    func release(reader: Int?) -> [(index: Int, size: PixelSize?)] {
        var ready: [(index: Int, size: PixelSize?)] = []
        var kept: [(index: Int, size: PixelSize?)] = []
        for page in held {
            if let reader, !PageFetchOrder.mayShow(page.index, reader: reader, inFlight: inFlight) {
                kept.append(page)
            } else {
                ready.append(page)
            }
        }
        held = kept
        return ready
    }
}

/// Downloads one page of a `RemoteReaderView` into its cache file, for the reader's download task group.
/// `fetch` is not Sendable, so a child task cannot hold it; it holds this main-actor object and calls in. A child task written
/// as a `@MainActor` closure that reads the view's `fetch` stops the compiler instead ("Pattern that the region-based isolation
/// checker does not understand how to check").
@MainActor
private final class PageDownloader {
    private let fetch: (Int) async throws -> Data

    init(fetch: @escaping (Int) async throws -> Data) {
        self.fetch = fetch
    }

    /// Fetches the 0-based page, writes it to `file` off the main thread, and reads its pixel size from the bytes.
    func download(_ index: Int, to file: URL) async throws -> (index: Int, size: PixelSize?) {
        let data = try await fetch(index)
        let size = try await Task.detached(priority: .userInitiated) { () throws -> PixelSize? in
            try data.write(to: file, options: .atomic)
            return ImageHeader.pixelSize(of: data)
        }.value
        return (index, size)
    }
}

private extension View {
    func komgaAlert(_ message: Binding<String?>, title: String = "Couldn't load from server", onDismiss: @escaping () -> Void = {}) -> some View {
        alert(
            title,
            isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })
        ) {
            Button("OK") { message.wrappedValue = nil; onDismiss() }
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

/// Every book of a series, paging through the server.
func komgaBooks(_ route: KomgaBooksRoute) async throws -> [KomgaBook] {
    var all: [KomgaBook] = []
    var page = 0
    while true {
        let result: KomgaPage<KomgaBook> = try await komgaGet(route.server.api.books(series: route.series.id, page: page), source: route.server.source)
        all += result.content
        if result.last || result.content.isEmpty { return all }
        page += 1
    }
}
