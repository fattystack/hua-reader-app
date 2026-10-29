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
            .navigationDestination(for: KomgaLatestRoute.self) { route in
                KomgaList(
                    title: "Latest", source: route.server.source, url: { route.server.api.latestSeries(page: $0) }
                ) { seriesRow($0, server: route.server) }
            }
            .navigationDestination(for: KomgaBooksRoute.self) { KomgaBooksView(route: $0) }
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
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            if done {
                Spacer()
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct KomgaLibrariesView: View {
    let server: KomgaServer
    @State private var libraries: [KomgaLibrary] = []
    @State private var loaded = false
    @State private var errorMessage: String?

    var body: some View {
        List(libraries) { library in
            NavigationLink(value: KomgaSeriesRoute(server: server, library: library)) {
                Label(library.name, systemImage: "books.vertical")
            }
        }
        .overlay {
            if !loaded {
                ProgressView()
            } else if libraries.isEmpty && errorMessage == nil {
                ContentUnavailableView("No Libraries", systemImage: "books.vertical")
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
        List {
            ForEach(items) { row($0) }
            if !last && !items.isEmpty {
                ProgressView().frame(maxWidth: .infinity).onAppear { Task { await fetch(from: pages, count: 1) } }
            }
        }
        .overlay {
            if loading && items.isEmpty {
                ProgressView()
            } else if last && items.isEmpty && errorMessage == nil {
                ContentUnavailableView("Nothing Here", systemImage: "books.vertical")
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

private struct KomgaBooksView: View {
    let route: KomgaBooksRoute
    @State private var books: [KomgaBook] = []
    @State private var loaded = false
    @State private var newestFirst = false
    @State private var errorMessage: String?
    @State private var reading: KomgaBook?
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
    @Query private var comics: [ComicRecord]
    @Query private var savedSeries: [SavedSeries]

    private var saved: SavedSeries? { savedSeries.first { $0.serverID == route.server.source.id && $0.seriesID == route.series.id } }

    /// Library comics of this series, by title: how a chapter is matched to what the queue imported.
    private var seriesComics: [String: ComicRecord] {
        Dictionary(comics.filter { $0.seriesName == route.series.title }.map { ($0.title, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// The book in progress, else the first unread one.
    private var resumeBook: KomgaBook? {
        books.last { $0.readProgress.map { !$0.completed } ?? false } ?? books.first { $0.readProgress == nil }
    }

    var body: some View {
        let server = route.server
        let shown = newestFirst ? Array(books.reversed()) : books
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                hero
                actionRow
                SeriesAboutSection(info: about)
                HStack {
                    Text("\(books.count) \(books.count == 1 ? "Chapter" : "Chapters")")
                        .font(.title3.bold())
                    Spacer()
                    Button { newestFirst.toggle() } label: {
                        Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Sort chapters")
                    .accessibilityValue(newestFirst ? "Newest first" : "Oldest first")
                }
                .padding(.horizontal, 16)
                .padding(.top, 20)
                ForEach(shown) { book in
                    HStack(spacing: 0) {
                        Button { reading = book } label: {
                            ChapterRow(book: book)
                        }
                        .buttonStyle(.plain)
                        downloadButton(book)
                    }
                    Divider().padding(.leading, 16)
                }
                moreLikeThis
            }
            .padding(.bottom, 96)
        }
        .background(alignment: .top) {
            LinearGradient(colors: [Color.accentColor.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 360).ignoresSafeArea()
        }
        .overlay {
            if !loaded { ProgressView() } else if books.isEmpty && errorMessage == nil {
                ContentUnavailableView("Nothing Here", systemImage: "books.vertical")
            }
        }
        .overlay(alignment: .bottom) {
            if let book = resumeBook {
                Button { reading = book } label: {
                    Label(book.readProgress == nil ? "Start" : "Resume", systemImage: "book.fill")
                        .font(.headline)
                        .padding(.horizontal, 22)
                        .frame(minHeight: 50)
                        .foregroundStyle(.white)
                        .background(Color.accentColor, in: Capsule())
                        .shadow(color: Color.accentColor.opacity(0.4), radius: 12, y: 6)
                }
                .padding(.bottom, 12)
                .accessibilityLabel("\(book.readProgress == nil ? "Start" : "Resume") \(book.title)")
            }
        }
        .navigationTitle(route.series.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Download All Chapters") {
                        downloads.add(missingBooks, series: route.series.title, api: route.server.api, source: route.server.source,
                                      importer: importer, context: modelContext)
                    }
                    .disabled(missingBooks.isEmpty)
                } label: {
                    Image(systemName: "arrow.down.circle")
                }
                .accessibilityLabel("Download options")
            }
        }
        .modifier(ReaderCover(comicID: $openComic))
        .sheet(isPresented: $tracking) { TrackingSheet(series: route.series.title) }
        .task(id: reload) { await load() }
        .task { await loadSimilar() }
        .komgaAlert($errorMessage)
        .fullScreenCover(item: $reading, onDismiss: { reload += 1 }) {
            RemoteReaderView(
                cache: server.api.cacheKey(book: $0.id).map { "komga/" + $0 }, count: $0.media.pagesCount, start: $0.startIndex, source: server.source,
                pageURL: { [api = server.api, id = $0.id] in api.page(book: id, number: $0 + 1) },
                save: { [api = server.api, id = $0.id, count = $0.media.pagesCount, source = server.source] index in
                    guard let url = api.readProgress(book: id) else { return }
                    try await ServerClient.send(
                        url, method: "PATCH",
                        body: KomgaAPI.progressBody(index: index, count: count), source: source
                    )
                },
                finished: { [tracking = trackingController, title = $0.title, series = route.series.title] in
                    Task { await tracking.recordFinished(title: title, series: series) }
                },
                visit: { [book = $0] page in recordVisit(book, page: page) },
                title: $0.title, series: route.series.title, modeKey: "komga:\(server.source.id):\(route.series.id)"
            )
        }
    }

    /// Streaming leaves a History entry on the series record, created as not-in-library when needed.
    private func recordVisit(_ book: KomgaBook, page: Int) {
        SavedSeries.recordRead(
            modelContext, server: route.server.source.id, series: route.series.id, title: route.series.title,
            thumbnail: route.server.api.seriesThumbnail(route.series.id)?.absoluteString, chapter: book.title,
            number: ChapterProgress.number(of: book.id, in: books.map(\.id)), count: books.count, page: page
        )
    }

    /// The heart saves or unsaves the series only; a series that has been read stays behind for History.
    private func toggleSaved() {
        if let saved {
            if saved.inLibrary && saved.lastReadAt == nil { modelContext.delete(saved) } else { saved.inLibrary.toggle() }
        } else {
            let new = SavedSeries(
                serverID: route.server.source.id, seriesID: route.series.id, title: route.series.title,
                thumbnailURL: route.server.api.seriesThumbnail(route.series.id)?.absoluteString
            )
            new.inLibrary = true
            new.chapterCount = books.count
            new.alternativeTitles = about.alternativeTitles
            modelContext.insert(new)
        }
        try? modelContext.save()
    }

    @ViewBuilder
    private func downloadButton(_ book: KomgaBook) -> some View {
        let stem = DownloadItem.stem(of: book.title)
        let url = route.server.api.file(book: book.id)
        let item = url.flatMap { downloads.item($0) }
        let library = seriesComics
        switch DownloadQueueState.status(of: item, stem: stem, library: Set(library.keys)) {
        case .notDownloaded:
            Button {
                downloads.add([book], series: route.series.title, api: route.server.api, source: route.server.source,
                              importer: importer, context: modelContext)
            } label: {
                Image(systemName: "arrow.down.circle").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Download \(book.title)")
        case .inProgress:
            ProgressView().frame(width: 44, height: 44)
                .accessibilityLabel("Downloading \(book.title)")
        case .downloaded:
            Button { openComic = library[stem]?.id } label: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).frame(width: 44, height: 44)
            }
            .disabled(library[stem] == nil)
            .accessibilityLabel("Downloaded \(book.title)")
            .accessibilityHint("Opens the downloaded copy")
        }
    }

    private var hero: some View {
        HStack(alignment: .bottom, spacing: 16) {
            OPDSThumbnail(url: route.server.api.seriesThumbnail(route.series.id), source: route.server.source)
                .frame(width: 112, height: 168)
                .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(series.title).font(.title2.bold())
                if let author = series.authorText {
                    Text(author).font(.body).foregroundStyle(.secondary)
                }
                Text([series.statusText, route.server.title].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// Chapters that are neither downloaded nor downloading.
    private var missingBooks: [KomgaBook] {
        let library = Set(seriesComics.keys)
        return books.filter {
            let item = route.server.api.file(book: $0.id).flatMap { downloads.item($0) }
            return DownloadQueueState.status(of: item, stem: DownloadItem.stem(of: $0.title), library: library) == .notDownloaded
        }
    }

    private var actionRow: some View {
        let inLibrary = saved?.inLibrary == true
        return HStack(spacing: 0) {
            actionButton(inLibrary ? "In Library" : "Add to Library", inLibrary ? "heart.fill" : "heart", highlighted: inLibrary) {
                toggleSaved()
            }
            .accessibilityLabel(inLibrary ? "In Library" : "Add to Library")
            .accessibilityHint(inLibrary ? "Removes the series from your Library" : "Saves the series without downloading it")
            // shortcut: follow-per-series for Chapter Alerts doesn't exist (all server series are followed).
            Group {
                if let url = route.server.api.seriesPage(route.series.id) {
                    ShareLink(item: url, subject: Text(route.series.title)) { actionLabel("Share", "square.and.arrow.up") }
                } else {
                    ShareLink(item: route.series.title) { actionLabel("Share", "square.and.arrow.up") }
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Share \(route.series.title)")
            actionButton("Tracking", "chart.line.uptrend.xyaxis", highlighted: trackingController.isLinked(series: route.series.title)) {
                tracking = true
            }
            .accessibilityLabel("Tracking")
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private func actionButton(_ title: String, _ symbol: String, highlighted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { actionLabel(title, symbol, highlighted: highlighted) }
            .frame(maxWidth: .infinity)
    }

    private func actionLabel(_ title: String, _ symbol: String, highlighted: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.title3).frame(height: 28)
            Text(title).font(.caption.weight(.medium))
        }
        .foregroundStyle(highlighted ? Color.accentColor : .secondary)
        .frame(maxWidth: .infinity, minHeight: 56)
        .contentShape(Rectangle())
    }

    private var series: KomgaSeries { fetched ?? route.series }

    private var about: SeriesAboutInfo {
        let series = series
        let parsed = self.parsed ?? Self.parse(series)
        return SeriesAboutInfo(
            title: series.title, author: series.authorText, status: series.statusText, sourceName: route.server.title,
            genres: series.genreChips, summary: parsed.summary, alternativeTitles: parsed.alternativeTitles, stats: parsed.stats,
            cover: AnyView(OPDSThumbnail(url: route.server.api.seriesThumbnail(series.id), source: route.server.source)))
    }

    private static func parse(_ series: KomgaSeries) -> SeriesDescription {
        SeriesDescription.parse(series.metadata?.summary ?? "", title: series.title, extraTitles: series.alternateTitleList)
    }

    @ViewBuilder
    private var moreLikeThis: some View {
        if !similar.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("More Like This").font(.title3.bold()).padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(similar) { series in
                            NavigationLink(value: KomgaBooksRoute(server: route.server, series: series)) {
                                VStack(alignment: .leading, spacing: 6) {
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
                    .padding(.horizontal, 16)
                }
            }
            .padding(.top, 28)
        }
    }

    /// A failure just leaves the shelf hidden.
    // shortcut: only the server's first 200 series are compared, upgrade to Komga's genre filter if libraries outgrow that.
    private func loadSimilar() async {
        guard let page: KomgaPage<KomgaSeries> = try? await komgaGet(route.server.api.someSeries, source: route.server.source) else { return }
        similar = route.series.similar(in: page.content)
    }

    private func load() async {
        do {
            if route.series.metadata == nil {
                fetched = try? await komgaGet(route.server.api.series(id: route.series.id), source: route.server.source)
            }
            parsed = Self.parse(series)
            let all = try await komgaBooks(route)
            books = all
            // A Library row carries no metadata; without the server's answer the stored titles stay as they are.
            if let saved, series.metadata != nil, saved.alternativeTitles != about.alternativeTitles {
                saved.alternativeTitles = about.alternativeTitles
            }
        } catch {
            errorMessage = LoadFailure.reason(error)
        }
        loaded = true
    }
}

private struct ChapterRow: View {
    let book: KomgaBook

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.body.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                Text(book.statusText)
                    .font(.footnote)
                    .foregroundStyle(book.readProgress.map { !$0.completed } ?? false ? Color.accentColor : .secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Streams the pages of a server book or source chapter into the caches folder, opens at `start` and reports page turns through `save`.
/// Reads like the library reader: the same tap zones turn the page or open the menu, the bars start hidden, the reading
/// mode (comics, manga or webtoon) is remembered per series under `modeKey`, and the display settings are the shared ones.
struct RemoteReaderView: View {
    /// Folder below the caches directory; nil when the server sent an id that is not safe to use in a path.
    let cache: String?
    let count: Int
    let start: Int
    /// Bytes of a 0-based page.
    let fetch: (Int) async throws -> Data
    let save: (Int) async throws -> Void
    /// Called each time the reader reaches the last page.
    let finished: () -> Void
    /// Called with the 0-based page on open and on each page turn.
    let visit: (Int) -> Void
    let errorTitle: String
    /// Shown in the title capsule as "series / chapter"; nothing when nil.
    let title: String?
    let series: String?
    /// The reading mode picked here is kept under this key; nil starts from the default every time.
    let modeKey: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage("readerBackground") private var backgroundRaw = ReaderBackground.black.rawValue
    @AppStorage("readerBrightness") private var brightness = 1.0
    @AppStorage("readerKeepAwake") private var keepAwake = true
    @AppStorage("readerSpreads") private var spreads = true
    @AppStorage(ReaderTapHint.seenKey) private var tapHintSeen = false
    @State private var urls: [URL] = []
    /// Pages that are in the cache, and the sizes of those whose header was readable.
    @State private var have: Set<Int> = []
    @State private var sizes: [Int: PixelSize] = [:]
    @State private var mode = ReadingMode.ltr
    /// Hidden when the chapter opens. A center tap shows the bars. The loading cover keeps its own close button.
    @State private var chrome = false
    @State private var showDisplay = false
    @State private var seekToken = 0
    @State private var page = 0
    @State private var sent = -1
    @State private var syncTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var downloadError: String?
    @State private var botCheckURL: URL?
    @State private var botCheckPackage = ""
    @State private var browser: BrowserRequest?

    init(
        cache: String?, count: Int, start: Int, fetch: @escaping (Int) async throws -> Data, save: @escaping (Int) async throws -> Void,
        finished: @escaping () -> Void = {}, visit: @escaping (Int) -> Void = { _ in }, errorTitle: String = "Couldn't load from server",
        title: String? = nil, series: String? = nil, modeKey: String? = nil
    ) {
        self.cache = cache
        self.count = count
        self.start = start
        self.fetch = fetch
        self.save = save
        self.finished = finished
        self.visit = visit
        self.errorTitle = errorTitle
        self.title = title
        self.series = series
        self.modeKey = modeKey
    }

    /// A server book: `pageURL` gives the 0-based page's address, fetched with the server's credentials.
    init(
        cache: String?, count: Int, start: Int, source: ServerSource, pageURL: @escaping (Int) -> URL?,
        save: @escaping (Int) async throws -> Void, finished: @escaping () -> Void = {}, visit: @escaping (Int) -> Void = { _ in },
        title: String? = nil, series: String? = nil, modeKey: String? = nil
    ) {
        self.init(cache: cache, count: count, start: start, fetch: { index in
            guard let url = pageURL(index) else { throw ServerError.network("Invalid page link.") }
            return try await ServerClient.data(url, source: source)
        }, save: save, finished: finished, visit: visit, title: title, series: series, modeKey: modeKey)
    }

    /// UserDefaults key for the reading mode of a streamed series.
    static func modeDefaultsKey(_ modeKey: String) -> String { "readingMode:" + modeKey }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                background.color.ignoresSafeArea()
                if urls.isEmpty {
                    ProgressView().tint(background.foreground).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel("Opening book")
                } else {
                    reader(size: geo.size).ignoresSafeArea()
                    Color.black.opacity(1 - brightness)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    NightLightOverlay()
                    if chrome {
                        chromeOverlay(perSlot: readerPerSlot(spreads: spreads, size: geo.size)).transition(.opacity)
                    } else {
                        ReaderPagePill(page: page, count: count)
                    }
                    if !tapHintSeen {
                        ReaderTapZoneHint(mode: mode) { tapHintSeen = true }
                            .transition(.opacity)
                    }
                }
                if let downloadError {
                    VStack(spacing: 8) {
                        Text(downloadError).font(.subheadline).multilineTextAlignment(.center)
                        Button("Retry") { self.downloadError = nil; Task { await open() } }.buttonStyle(.borderedProminent)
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
        .onAppear { UIApplication.shared.isIdleTimerDisabled = keepAwake }
        .onChange(of: keepAwake) { _, newValue in UIApplication.shared.isIdleTimerDisabled = newValue }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .sheet(isPresented: $showDisplay) {
            ReaderSettingsSheet(
                mode: Binding(get: { mode }, set: { pick in
                    mode = pick
                    // Only a pick here is kept, so a guessed or default mode still follows the Settings default later.
                    if let modeKey { UserDefaults.standard.set(pick.rawValue, forKey: Self.modeDefaultsKey(modeKey)) }
                }),
                modeScope: modeKey == nil ? nil : "this series"
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sensoryFeedback(.selection, trigger: mode) { _, _ in hapticsEnabled }
        .modifier(PageHaptic(enabled: hapticsEnabled && !urls.isEmpty, page: page))
        .onChange(of: page) { _, new in
            scheduleSync()
            visit(new)
            if new == urls.count - 1 { finished() }
        }
        .komgaAlert($errorMessage, title: errorTitle, onDismiss: { dismiss() })
        .inAppBrowser($browser) {
            botCheckURL = nil
            Task { await open() }
        }
    }

    private var background: ReaderBackground { ReaderBackground(rawValue: backgroundRaw) ?? .black }

    @ViewBuilder
    private func reader(size: CGSize) -> some View {
        if mode == .vertical {
            VerticalReader(
                pages: (0..<count).map { StoredPage(file: "", width: sizes[$0]?.width ?? 0, height: sizes[$0]?.height ?? 0) },
                urls: urls.indices.map { have.contains($0) ? urls[$0] : nil },
                page: $page, seekToken: seekToken, background: background.color, onCenterTap: { chrome.toggle() }
            )
        } else {
            PagedReader(
                urls: urls, rtl: mode == .rtl, perSlot: readerPerSlot(spreads: spreads, size: size),
                maxPixel: min(8192, max(size.width, size.height) * displayScale * 4),
                background: background.uiColor, page: $page, onCenterTap: { chrome.toggle() }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(page + 1) of \(urls.count)")
            .accessibilityAction(named: Text("Show controls")) { chrome = true }
        }
    }

    private func chromeOverlay(perSlot: Int) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ChromeIconButton(symbol: "xmark", label: "Close") { close() }
                if let title {
                    let heading = ChapterSubtitle.make(title: title, seriesName: series)
                    VStack(spacing: 1) {
                        Text(heading.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if let subtitle = heading.subtitle {
                            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .chromeGlass(Capsule())
                    .accessibilityElement(children: .combine)
                } else {
                    Spacer()
                }
            }
            Spacer()
            ReaderBottomBar(page: page, count: count, perSlot: perSlot, rtl: mode == .rtl, goTo: goTo) {
                showDisplay = true
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .environment(\.colorScheme, .dark)
        .tint(.accentColor)
    }

    private func goTo(_ newPage: Int) {
        page = newPage
        seekToken += 1
    }

    /// The saved mode for the series, else the user's fixed default, else a guess from the page shapes.
    /// Streamed books always read left to right before modes existed, so only the webtoon guess changes that.
    private func initialMode() -> ReadingMode {
        if let modeKey, let saved = UserDefaults.standard.string(forKey: Self.modeDefaultsKey(modeKey)).flatMap(ReadingMode.init(rawValue:)) {
            return saved
        }
        if let fixed = UserDefaults.standard.string(forKey: ReadingMode.defaultPreferenceKey).flatMap(ReadingMode.init(rawValue:)) {
            return fixed
        }
        return ReadingMode.suggested(for: Array(sizes.values)) == .vertical ? .vertical : .ltr
    }

    /// Downloads pages from the saved one onward into the caches folder, showing the book once the first few are in.
    // shortcut: pages are fetched one at a time and never evicted; a very fast swipe can outrun the download,
    // and the folder is left to the system to purge. Fetch in parallel and re-trigger loads if that bites.
    private func open() async {
        guard count > 0 else { return dismiss() }
        guard let cache else {
            errorMessage = "The server sent an invalid book."
            return
        }
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(cache, isDirectory: true)
        let files = (1...count).map { folder.appendingPathComponent(String(format: "%05d", $0)) }
        let first = min(max(0, start), count - 1)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            have = Set(files.indices.filter { FileManager.default.fileExists(atPath: files[$0].path) })
            for step in 0..<count {
                let index = (first + step) % count
                if have.contains(index) {
                    if sizes[index] == nil, let size = ImageHeader.pixelSize(at: files[index]) { sizes[index] = size }
                } else {
                    let data = try await fetch(index)
                    try data.write(to: files[index], options: .atomic)
                    if let size = ImageHeader.pixelSize(of: data) { sizes[index] = size }
                    have.insert(index)
                }
                // Once: a Retry runs this again and must not send the reader back to the first page.
                if step == min(2, count - 1), urls.isEmpty {
                    mode = initialMode()
                    page = first
                    sent = first
                    urls = files
                    visit(first)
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
            if !Task.isCancelled { await push() }
        }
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
