import ReaderCore
import SwiftData
import SwiftUI

struct ExternalSourceRoute: Hashable {
    let pkg: String
    let name: String
    var icon: URL?
    /// Open on the Latest list instead of Popular (the row's long-press menu).
    var latest = false
    /// The source inside the package to open on; nil for the first.
    var source: Int?
    /// Open on a search for this instead of a list: a genre held on one of the package's series pages, or Browse
    /// search's "more from this source".
    var query = ""
    /// `query` is a genre: the source's own genre filter is set for it when the source has one.
    var genre = false
}

struct ExternalSeriesRoute: Hashable {
    let pkg: String
    let source: Int
    let series: ExternalSeries
    /// The source's site, so the series page can open it without asking the engine again.
    var baseURL: String = ""
    /// Pushed from History: open the Continue chapter as soon as the page has loaded.
    var resumes = false
}

extension ExternalSources {
    static func adapter(_ pkg: String) async -> any ExternalSourceAdapter { await ExternalSourceRegistry.shared.adapter(for: pkg) }
}

/// A package's icon: the copy saved at install, else its repository's link (http/https, 2 MB cap); its first letter while loading or on failure.
struct SourceIcon: View {
    let url: URL?
    var file: URL?
    let name: String
    /// 32pt and r8 by default, the Browse source row size.
    var size: CGFloat = 32
    private static let maxBytes = 2 << 20
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 14 / 32, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.raised)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size / 4, style: .continuous))
        .accessibilityHidden(true)
        .task(id: [file, url]) {
            if let file {
                let key = "icon-file:\(file.path)"
                if let cached = RemoteCoverCache.image(for: key) { image = cached; return }
                let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: file) }.value
                if let data, let local = await RemoteCoverCache.decode(data, key: key) { image = local; return }
            }
            guard let url, ["http", "https"].contains(url.scheme?.lowercased()) else { return }
            let key = "icon:\(url.absoluteString)"
            if let cached = RemoteCoverCache.image(for: key) { image = cached; return }
            guard let data = await Self.fetch(url), let loaded = await RemoteCoverCache.decode(data, key: key) else { return }
            image = loaded
        }
    }

    private static func fetch(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (bytes, response) = try? await URLSession.shared.bytes(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= Int64(maxBytes) else { return nil }
        var body = Data()
        do {
            for try await byte in bytes {
                body.append(byte)
                if body.count > maxBytes { return nil }
            }
        } catch { return nil }
        return body
    }
}

/// A cover loaded through the source (it may need that source's own headers).
struct ExternalCover: View {
    let pkg: String
    let source: Int
    let url: String
    /// The series page supplies its own 112×168 clip. Grids clip to `radius`; rows pass `Theme.thumbRadius`.
    var fills = false
    var radius: CGFloat = Theme.coverRadius
    /// True where the cover must work offline (Library, series page). Browse and search covers stay purgeable.
    var keep = false
    @State private var image: UIImage?

    var body: some View {
        coverShape
            .task(id: url) {
                image = nil // a reused row must not keep the previous series' cover
                guard !url.isEmpty else { return }
                // A cover saved once shows from disk, with or without a connection.
                let pkg = pkg, url = url, keep = keep
                let key = memoryKey
                if let cached = RemoteCoverCache.image(for: key) { image = cached; return }
                let saved = await Task.detached(priority: .userInitiated) { ExternalOfflineCache.cover(pkg: pkg, url: url, keep: keep) }.value
                if let saved, let cached = await RemoteCoverCache.decode(saved, key: key) {
                    image = cached
                    return
                }
                let adapter = await ExternalSources.adapter(pkg)
                guard let data = try? await adapter.image(source: source, page: ExternalPage(index: 0, name: "", url: "", image_url: url)),
                      let fetched = await RemoteCoverCache.decode(data, key: key) else { return }
                image = fetched
                Task.detached(priority: .utility) { ExternalOfflineCache.saveCover(data, pkg: pkg, url: url, keep: keep) }
            }
            .accessibilityHidden(true)
    }

    private var memoryKey: String { "external:\(pkg):\(url)" }

    private var coverShape: some View {
        // A cover already in memory draws on the first frame, so scrolling back never flashes the placeholder.
        let shown = image ?? (url.isEmpty ? nil : RemoteCoverCache.image(for: memoryKey))
        let tile = Rectangle().fill(.quaternary)
            .overlay { if let shown { Image(uiImage: shown).resizable().scaledToFill() } }
        return Group {
            if fills {
                tile.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                tile.aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
        }
        .publishesCover(shown)
    }
}

/// One source's browse screen, as mihon's: chips for Popular, Latest (when the source has it), Filter (when the source
/// has filters) and saved searches under the search bar. Popular and Latest put the filters back to the source's
/// defaults; Filter opens the source's own filters and searches with them, keeping the query.
struct ExternalSourceView: View {
    let route: ExternalSourceRoute
    @State private var sources: [ExternalSourceInfo] = []
    @State private var selected = 0
    @State private var items: [ExternalSeries] = []
    @State private var page = 1
    @State private var hasNext = false
    @State private var loading = false
    @State private var failure: ExternalSourceError?
    @State private var text = ""
    @State private var term = ""
    @State private var listing = Listing.popular
    /// Popular or Latest, whichever was picked last: where clearing a plain search goes back to.
    @State private var feed = Listing.popular
    /// The filters as the sheet shows them (mihon's `state.filters`): the source's list with the edits made so far.
    @State private var filters: [SourceFilter] = []
    /// The source's list as it last built it, untouched.
    @State private var defaults: [SourceFilter] = []
    /// The states the Filter search on screen runs with. Nil for a plain search with the source's defaults.
    @State private var applied: [SourceFilter]?
    @State private var filterVersion = 0
    @State private var showFilters = false
    @State private var savedSearches: [SavedSourceSearch] = []
    /// The saved search on screen, whose chip is chosen.
    @State private var savedSearchID: UUID?
    @State private var generation = 0
    @State private var browser: BrowserRequest?
    /// The route's genre, until it has been looked for in the source's filters.
    @State private var pendingGenre: String?
    private enum Listing: Hashable { case popular, latest, search }
    @State private var library = ExternalLibraryController()
    @Query(filter: #Predicate<SavedSeries> { $0.inLibrary && $0.externalPkg != nil }) private var savedSeries: [SavedSeries]

    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The Library's grid, so covers keep their size and line up with the page margin when one is added.
    private var columns: [GridItem] { Theme.coverGridColumns(sizeClass, alignment: .top) }

    init(route: ExternalSourceRoute) {
        self.route = route
        let query = route.query.trimmingCharacters(in: .whitespaces)
        // A route with a query (a genre, or Browse search's "more from this source") opens on that search.
        _listing = State(initialValue: !query.isEmpty ? .search : route.latest ? .latest : .popular)
        _feed = State(initialValue: route.latest ? .latest : .popular)
        _selected = State(initialValue: route.source ?? 0)
        _text = State(initialValue: query)
        _term = State(initialValue: query)
        _pendingGenre = State(initialValue: route.genre && !query.isEmpty ? query : nil)
    }

    var body: some View {
        let saved = savedSeries.externalByKey
        ScrollView {
            LazyVGrid(columns: columns, spacing: Theme.gridRowGap) {
                ForEach(items) { series in
                    let entry = saved[SavedSeries.externalKey(pkg: route.pkg, source: selected, url: series.url)]
                    NavigationLink(value: ExternalSeriesRoute(pkg: route.pkg, source: selected, series: series, baseURL: currentSource?.baseURL ?? "")) {
                        VStack(alignment: .leading, spacing: 6) {
                            ExternalCover(pkg: route.pkg, source: selected, url: series.thumbnail_url).libraryBadge(entry != nil)
                            Text(series.title).font(.footnote).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .externalLibraryActions(library, pkg: route.pkg, source: selected, series: series, saved: entry, style: .coverPress)
                    .onAppear { if series == items.last, hasNext, !loading { Task { await load(reset: false) } } }
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 4)
            if loading { ProgressView().frame(maxWidth: .infinity).padding() }
        }
        .safeAreaInset(edge: .top, spacing: 0) { chips }
        .externalLibraryDialogs(library)
        .overlay { status }
        .themedPage()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    SourceIcon(url: route.icon, file: ExternalSources.root.appending(path: "\(route.pkg)/icon.png"), name: route.name)
                    Text(title).font(.headline)
                }
            }
        }
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search \(route.name)")
        .onSubmit(of: .search) { search(text) }
        // Searches as the reader types, once typing pauses: the source is asked once per pause, not per letter, and
        // an answer to an older term is dropped by `load`'s generation.
        .task(id: text) {
            let typed = text.trimmingCharacters(in: .whitespaces)
            guard !typed.isEmpty, typed != term else { return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            search(typed)
        }
        .onChange(of: text) { _, new in
            guard new.isEmpty, !term.isEmpty else { return }
            term = ""
            if applied == nil { listing = feed }
            Task { await load(reset: true) }
        }
        .toolbar {
            // The source picker (packages with one source per language) and the site, in one compact menu.
            if sources.count > 1 || sourceBaseURL != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if sources.count > 1 {
                            Picker("Source", selection: $selected) {
                                ForEach(sources) { Text("\($0.name) (\($0.lang))").tag($0.index) }
                            }
                            .pickerStyle(.menu)
                        }
                        if let url = sourceBaseURL {
                            Divider()
                            Button("Open in browser", systemImage: "globe") { browser = BrowserRequest(url: url, packageID: route.pkg) }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .frame(minWidth: 28, minHeight: 28)
                    }
                    .accessibilityLabel("More")
                    .accessibilityIdentifier("external-more")
                }
            }
        }
        .sheet(isPresented: $showFilters) {
            SourceFilterSheet(
                filters: $filters,
                version: filterVersion,
                savedSearches: savedSearches,
                onReset: { Task { await resetFilters() } },
                onFilter: applyFilters,
                onSave: saveSearch(named:),
                onOpen: open,
                onDelete: delete
            )
        }
        .inAppBrowser($browser) { Task { await load(reset: true) } }
        .onChange(of: selected) { sourceChanged() }
        .task {
            // Coming back from a series keeps the list, its pages and the scroll place instead of loading page 1 again.
            guard items.isEmpty else { return }
            let adapter = await ExternalSources.adapter(route.pkg)
            sources = (try? await adapter.sources()) ?? []
            savedSearches = SavedSourceSearches.load(pkg: route.pkg, source: selected)
            if listing == .latest, currentSource?.supportsLatest == false { listing = .popular; feed = .popular }
            if pendingGenre != nil, let fresh = await sourceFilters(), showGenre(in: fresh) {
                await load(reset: true)
                return
            }
            await load(reset: true)
            // After the first page: the engine runs one call at a time, and a source may fetch its genres here.
            guard let fresh = await sourceFilters() else { return }
            if showGenre(in: fresh) {
                await load(reset: true)
                return
            }
            filters = fresh
            filterVersion += 1
        }
    }

    /// mihon's chip row: Popular, Latest when the source has it, Filter when it has filters, then the saved searches.
    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                BrowseChip(title: "Popular", icon: "heart.fill", selected: listing == .popular) { show(.popular) }
                if currentSource?.supportsLatest ?? true {
                    BrowseChip(title: "Latest", icon: "checkmark.seal", selected: listing == .latest) { show(.latest) }
                }
                if filters.contains(where: \.isShown) {
                    BrowseChip(title: "Filter", icon: "line.3.horizontal.decrease", selected: listing == .search && savedSearchID == nil) {
                        openFilters()
                    }
                    .accessibilityIdentifier("external-filter")
                }
                ForEach(savedSearches) { search in
                    BrowseChip(title: search.name, selected: savedSearchID == search.id) { open(search) }
                        .contextMenu {
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(search) }
                        }
                }
            }
            .padding(.horizontal, Theme.margin)
        }
        .background(Theme.background)
    }

    @ViewBuilder
    private var status: some View {
        if let failure {
            SourceLoadFailure(error: failure, prominent: true, blockingURL: sourceBaseURL) {
                Task { await load(reset: true) }
            } browse: { browser = BrowserRequest(url: $0, packageID: route.pkg) }
        } else if !loading && items.isEmpty && generation > 0 {
            if !term.isEmpty {
                ContentUnavailableView.search(text: term)
            } else if applied != nil {
                ContentUnavailableView("No matches", systemImage: "line.3.horizontal.decrease", description: Text("Try fewer filters."))
            } else {
                ContentUnavailableView("Nothing here", systemImage: "books.vertical")
            }
        }
    }

    private var title: String {
        sources.count > 1 ? sources[min(selected, sources.count - 1)].name : route.name
    }

    /// The source whose list is on screen. Its base URL is where the globe button opens.
    private var currentSource: ExternalSourceInfo? {
        guard !sources.isEmpty else { return nil }
        return sources.first { $0.index == selected } ?? sources[min(selected, sources.count - 1)]
    }

    private var sourceBaseURL: URL? { currentSource.flatMap { SourceLinks.page(base: $0.baseURL, path: nil) } }

    /// Popular or Latest: clears the search and puts the filters back to the source's defaults, as mihon does.
    private func show(_ next: Listing) {
        term = ""
        text = ""
        applied = nil
        savedSearchID = nil
        listing = next
        feed = next
        Task {
            await load(reset: true)
            await resetFilters()
        }
    }

    /// A held genre as the source's own filter, the way mihon's `searchGenre` opens it: that genre ticked in the
    /// source's list (the sheet shows it), no query, searched as Filter. False when the source has no filter by that
    /// name, or the screen has moved on from the genre's text search; the text search then stays.
    private func showGenre(in fresh: [SourceFilter]) -> Bool {
        guard let genre = pendingGenre else { return false }
        guard listing == .search, applied == nil, term == genre,
              let picked = SourceFilter.selectingGenre(genre, in: fresh) else {
            // Looked for once before the first page and once after it; a source with genres has them by then.
            if !items.isEmpty || generation > 0 { pendingGenre = nil }
            return false
        }
        pendingGenre = nil
        filters = picked
        filterVersion += 1
        applied = picked
        savedSearchID = nil
        term = "" // before the field, so clearing it doesn't go back to the feed
        text = ""
        listing = .search
        return true
    }

    /// The sheet's Filter button: searches with the states set in the sheet and the text in the search field.
    private func applyFilters() {
        applied = filters
        savedSearchID = nil
        term = text.trimmingCharacters(in: .whitespaces)
        listing = .search
        Task { await load(reset: true) }
    }

    private func openFilters() {
        showFilters = true
        // Untouched filters are read again: a source that fetches its genres on first use has them by now, so the
        // sheet shows them without a Reset.
        guard filters == defaults else { return }
        let before = filters
        Task {
            guard let fresh = await sourceFilters(), fresh != before, filters == before else { return }
            filters = fresh
            filterVersion += 1
        }
    }

    /// The source's list as it builds it now: mihon's `resetFilters`, and what a source that loads its genres needs
    /// before they show. A source with no filters, or one that fails here, shows no Filter chip.
    private func resetFilters() async {
        guard let fresh = await sourceFilters() else { return }
        filters = fresh
        filterVersion += 1
    }

    private func sourceFilters() async -> [SourceFilter]? {
        let source = selected
        let adapter = await ExternalSources.adapter(route.pkg)
        guard let fresh = try? await adapter.filters(source: source), source == selected else { return nil }
        defaults = fresh
        return fresh
    }

    /// Komikku's saved search: today's filter list with the saved states put back on it, and the saved query.
    private func open(_ search: SavedSourceSearch) {
        Task {
            let fresh = await sourceFilters() ?? defaults
            let list = SourceFilter.applying(search.filters, to: fresh)
            filters = list
            filterVersion += 1
            applied = list
            savedSearchID = search.id
            term = search.query
            text = search.query
            listing = .search
            await load(reset: true)
        }
    }

    private func saveSearch(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let search = SavedSourceSearch(name: trimmed, query: text.trimmingCharacters(in: .whitespaces), filters: filters)
        savedSearches = SavedSourceSearch.adding(search, to: savedSearches)
        SavedSourceSearches.save(savedSearches, pkg: route.pkg, source: selected)
    }

    private func delete(_ search: SavedSourceSearch) {
        savedSearches.removeAll { $0.id == search.id }
        SavedSourceSearches.save(savedSearches, pkg: route.pkg, source: selected)
        if savedSearchID == search.id { savedSearchID = nil }
    }

    /// Another language of the package: its own filters and saved searches, and no filters carried over.
    private func sourceChanged() {
        applied = nil
        savedSearchID = nil
        filters = []
        defaults = []
        filterVersion += 1
        savedSearches = SavedSourceSearches.load(pkg: route.pkg, source: selected)
        if listing == .search, term.isEmpty { listing = feed }
        if listing == .latest, currentSource?.supportsLatest == false { listing = .popular; feed = .popular }
        Task {
            await load(reset: true)
            await resetFilters()
        }
    }

    private func search(_ typed: String) {
        let next = typed.trimmingCharacters(in: .whitespaces)
        guard next != term || listing != .search else { return }
        term = next
        // A search typed from Popular or Latest runs with the source's default filters; one typed during a
        // Filter search keeps its filters (mihon's `search(query)`).
        if listing != .search { applied = nil; savedSearchID = nil }
        listing = term.isEmpty && applied == nil ? feed : .search
        Task { await load(reset: true) }
    }

    private func load(reset: Bool) async {
        if reset { page = 1; items = []; hasNext = false }
        generation += 1
        let mine = generation
        loading = true
        failure = nil
        defer { if mine == generation { loading = false } }
        do {
            let adapter = await ExternalSources.adapter(route.pkg)
            let result: ExternalSeriesPage
            switch listing {
            case .search:
                if let applied {
                    result = try await adapter.search(source: selected, page: page, query: term, filters: applied)
                } else {
                    result = try await adapter.search(source: selected, page: page, query: term)
                }
            case .latest:
                result = try await adapter.latest(source: selected, page: page)
            case .popular:
                result = try await adapter.popular(source: selected, page: page)
            }
            guard mine == generation else { return } // a newer request owns the screen
            let known = Set(items.map(\.id))
            items += result.mangas.filter { !known.contains($0.id) }
            hasNext = result.has_next
            page += 1
        } catch {
            guard mine == generation, LoadFailure.reason(error) != nil else { return }
            failure = .of(error)
        }
    }
}

/// The browse screens' toolbar menu label: the list on screen with a chevron, sized to its text.
struct FeedMenuLabel: View {
    let title: String

    var body: some View {
        HStack(spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            Image(systemName: "chevron.down").font(.caption2.weight(.bold))
        }
        .fixedSize()
    }
}

/// A chapter with its pages, ready for the reader.
private struct ExternalReading: Identifiable {
    let chapter: ExternalChapter
    /// The page list; nil for a downloaded copy.
    let pages: ExternalChapterPages?
    /// The downloaded copy's page files, read instead of the source when the chapter is on this device.
    var files: [URL]? = nil
    /// The 0-based page the reader opens at: the saved one when this chapter was left part way.
    var start = 0
    var count: Int { files?.count ?? pages?.count ?? 0 }
    var id: String { chapter.url }
}

/// Series details and chapters: tap one to stream it from the source, or download it into the library.
/// Start opens the oldest chapter. The source keeps no progress, so the last chapter and page read are saved here
/// and Continue picks up from them.
///
/// The page's queries hold this one series, so opening it never fetches the whole library. Downloads are filed under
/// the title the source gives, which can differ from the browse list's, so this view keeps that title and builds the
/// page with it; when the source renames the series, the page's query of downloaded chapters follows.
struct ExternalSeriesView: View {
    let route: ExternalSeriesRoute
    @State private var title: String

    init(route: ExternalSeriesRoute) {
        self.route = route
        let remembered = ExternalOfflineCache.rememberedUpdate(pkg: route.pkg, source: route.source, seriesURL: route.series.url)
        _title = State(initialValue: remembered?.manga.title ?? route.series.title)
    }

    var body: some View {
        ExternalSeriesDetail(route: route, title: title) { title = $0 }
    }
}

private struct ExternalSeriesDetail: View {
    let route: ExternalSeriesRoute
    /// Hands `ExternalSeriesView` the title the source gave.
    let retitle: (String) -> Void
    @State private var series: ExternalSeries
    @State private var chapters: [ExternalChapter]
    /// The copy saved last visit has been looked for. Until then the chapter section shows no spinner: the list is a moment away.
    @State private var cacheChecked: Bool
    /// The source has answered once, with chapters or with a failure.
    @State private var answered = false
    @State private var failure: ExternalSourceError?
    @State private var oldestFirst = false
    @State private var opening: ExternalChapter?
    @State private var reading: ExternalReading?
    /// The chapter inside the open reader. Separate from `reading` so the cover stays presented.
    @State private var shownReading: ExternalReading?
    @State private var chapterShift: ChapterMotion?
    @Namespace private var zoom
    @State private var openComic: UUID?
    @Environment(DownloadQueue.self) private var downloads
    @Environment(ImportController.self) private var importer
    @Environment(Trackers.self) private var trackers
    @Environment(\.modelContext) private var modelContext
    @State private var showingTracking = false
    /// The downloaded chapters filed under this series' title.
    @Query private var comics: [ComicRecord]
    /// This series' package.
    @Query private var extensions: [InstalledExtensionRecord]
    /// This series' stored entries: the Library entry and the reading record.
    @Query private var savedExternal: [SavedSeries]
    @State private var library = ExternalLibraryController()
    @State private var browser: BrowserRequest?
    @State private var resolvedBase = ""
    @State private var failedChapter: ExternalChapter?
    /// The next chapter's page list, fetched while the reader was near the end of the one before it. A reference, so
    /// filling it never redraws the page (a redraw closes an open swipe or menu on a chapter row).
    @State private var preloaded = ExternalChapterPreload()

    /// `title` is the one downloads are filed under. A series opened earlier this launch starts from the copy in memory,
    /// so its chapters and Continue are there on the first frame.
    init(route: ExternalSeriesRoute, title: String, retitle: @escaping (String) -> Void) {
        self.route = route
        self.retitle = retitle
        let remembered = ExternalOfflineCache.rememberedUpdate(pkg: route.pkg, source: route.source, seriesURL: route.series.url)
        _series = State(initialValue: remembered?.manga ?? route.series)
        _chapters = State(initialValue: remembered?.chapters ?? [])
        _cacheChecked = State(initialValue: remembered != nil)
        let name: String? = title
        _comics = Query(filter: #Predicate<ComicRecord> { $0.seriesName == name })
        let pkg = route.pkg
        _extensions = Query(filter: #Predicate<InstalledExtensionRecord> { $0.pkg == pkg })
        let url = route.series.url
        let packageID: String? = route.pkg
        _savedExternal = Query(filter: #Predicate<SavedSeries> { $0.seriesID == url && $0.externalPkg == packageID })
    }

    /// Library comics of this series, by title: how a chapter is matched to what the queue imported. The query already
    /// holds only the comics filed under the series' title.
    private var seriesComics: [String: ComicRecord] {
        Dictionary(comics.map { ($0.title, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private var about: SeriesAboutInfo {
        let parsed = SeriesDescription.parse(series.description, title: series.title)
        let package = extensions.first { $0.pkg == route.pkg }
        let status = [1: "Ongoing", 2: "Completed", 3: "Licensed", 4: "Publishing finished", 5: "Cancelled", 6: "On hiatus"][series.status]
        return SeriesAboutInfo(
            title: series.title, author: series.author.isEmpty ? nil : series.author, artist: series.artist.isEmpty ? nil : series.artist,
            status: status, sourceName: package?.name, sourceLanguage: package?.lang.lowercased(),
            genres: series.genre.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
            summary: parsed.summary, alternativeTitles: parsed.alternativeTitles, stats: parsed.stats)
    }

    /// The series' genres and its package's language, for the reader's automatic mode. A package of several
    /// languages says "all", which names no style.
    private var readingHints: SeriesReadingHints {
        SeriesReadingHints(
            genres: SeriesReadingHints.genres(from: series.genre),
            language: extensions.first { $0.pkg == route.pkg }?.lang
        )
    }

    /// The package's own screen for this series' source, searching for a genre held on the page: with the source's
    /// own genre filter when it has one by that name, else as a text search.
    private var genreSearch: ((String) -> AnyView)? {
        guard let package = extensions.first(where: { $0.pkg == route.pkg }).map(ExternalPackage.init) else { return nil }
        let source = route.source
        return { genre in
            AnyView(ExternalSourceView(route: ExternalSourceRoute(
                pkg: package.pkg, name: package.name, icon: package.icon, source: source, query: genre, genre: true
            )))
        }
    }

    private var sourceBase: String { route.baseURL.isEmpty ? resolvedBase : route.baseURL }

    /// The series page, or the source's site when the series link is only a path.
    private var seriesBrowserURL: URL? { SourceLinks.page(base: sourceBase, path: series.url) }

    /// The page the source itself would open (its `getMangaUrl`). Asura Scans keeps `/series/<slug>` as the address
    /// but serves `/comics/<slug>-<id>`, so the base URL plus the address is a 404 there. `fallback` when the source
    /// can't say.
    private func seriesPageURL(fallback: URL) async -> URL {
        let adapter = await ExternalSources.adapter(route.pkg)
        return (try? await adapter.seriesPageURL(source: route.source, series: series)) ?? fallback
    }

    /// The Library entry while the series is in the Library.
    private var saved: SavedSeries? {
        let key = SavedSeries.externalKey(pkg: route.pkg, source: route.source, url: route.series.url)
        return savedExternal.first { $0.inLibrary && $0.externalKey == key }
    }

    /// The stored entry whether or not it is in the Library: reading a series saves its progress here either way.
    private var record: SavedSeries? {
        let key = SavedSeries.externalKey(pkg: route.pkg, source: route.source, url: route.series.url)
        return savedExternal.first { $0.externalKey == key }
    }

    /// The last chapter read. A downloaded chapter is read in the local reader, so its own progress says when it is finished.
    private var lastRead: LastReadChapter? {
        guard var last = record?.externalLastRead else { return nil }
        if !last.finished, let comic = seriesComics[DownloadItem.stem(of: last.title)], Self.copyStatus(comic).read == .read {
            last.finished = true
        }
        return last
    }

    /// A downloaded copy's own progress, kept by the local reader that opens it.
    private static func copyStatus(_ comic: ComicRecord) -> ChapterReadStatus {
        ChapterReadStatus(copyLastPage: comic.lastPage, pageCount: comic.pageCount, opened: comic.lastReadAt != nil)
    }

    /// The prefix of a chapter in the list made from downloaded copies when the source can't be reached. The source
    /// does not know those ids, so nothing is stored under them.
    private static let downloadedListingPrefix = "local:"

    private static func isDownloadedListing(_ chapter: ExternalChapter) -> Bool {
        chapter.url.hasPrefix(downloadedListingPrefix)
    }

    private var readingOrder: [ExternalChapter] {
        SeriesChapterOrder.readingOrder(chapters, storedNewestFirst: SeriesDetailCapabilities.external.storedNewestFirst)
    }

    /// Each chapter's state by URL: what this series' record says about that chapter alone, together with its
    /// downloaded copy's own progress. Reading a chapter never marks the ones before it. A record from before chapters
    /// were kept one by one knows only the chapter read last, so that one chapter is taken from it.
    private func readStatuses(
        _ ordered: [ExternalChapter], last: LastReadChapter?, library: [String: ComicRecord]
    ) -> [String: ChapterReadStatus] {
        let log = record?.externalChapterLog ?? ChapterReadLog()
        let lastIndex = LastReadResume.index(of: last, in: ordered.map(\.name))
        let lastPage = record?.lastPage ?? 0
        var statuses: [String: ChapterReadStatus] = [:]
        statuses.reserveCapacity(ordered.count)
        for (index, chapter) in ordered.enumerated() where statuses[chapter.url] == nil {
            var status = log.status(of: chapter.url)
            if status.read == .unread, index == lastIndex, let last {
                status = last.finished
                    ? ChapterReadStatus(read: .read)
                    : ChapterReadStatus(read: .inProgress, position: ChapterPagePosition(page: lastPage, count: 0))
            }
            let copy = library[DownloadItem.stem(of: chapter.name)].map { Self.copyStatus($0) }
            statuses[chapter.url] = status.merged(withCopy: copy)
        }
        return statuses
    }

    /// Saves the chapter and page being read, and marks that chapter read once its last page is reached; `pageCount`
    /// 0 when unknown.
    private func recordRead(_ chapter: ExternalChapter, page: Int, pageCount: Int) {
        let ordered = readingOrder
        SavedSeries.recordExternalRead(
            modelContext, pkg: route.pkg, source: route.source, series: series, chapter: chapter.name,
            chapterID: Self.isDownloadedListing(chapter) ? nil : chapter.url,
            position: ChapterProgress.number(of: chapter.url, in: ordered.map(\.url)), chapterCount: ordered.count,
            page: page, pageCount: pageCount
        )
    }

    /// Marks these chapters read, and only these.
    private func markRead(_ picked: [ExternalChapter]) {
        SavedSeries.markExternalRead(
            modelContext, pkg: route.pkg, source: route.source, series: series,
            chapters: picked.filter { !Self.isDownloadedListing($0) }, chapterCount: chapters.count
        )
    }

    /// Marks every chapter before `chapter` in reading order read.
    private func markPreviousRead(before chapter: ExternalChapter) {
        let ordered = readingOrder
        guard let index = ordered.firstIndex(of: chapter) else { return }
        markRead(Array(ordered[..<index]))
    }

    /// After a downloaded chapter is read in the local reader, its page goes into the series' record too, so the
    /// chapter keeps its state if the copy is deleted later, and Continue and History follow it.
    private func noteCopyRead(_ id: UUID) {
        guard let comic = comics.first(where: { $0.id == id }), comic.lastReadAt != nil,
              let chapter = chapters.first(where: { DownloadItem.stem(of: $0.name) == comic.title }) else { return }
        recordRead(chapter, page: comic.lastPage, pageCount: comic.pageCount)
    }

    private func changeLibrary() {
        // Removing goes through `SeriesLibraryControl.remove`, not here.
        if saved == nil {
            library.add(series, pkg: route.pkg, source: route.source, chapterCount: chapters.count, context: modelContext)
        }
    }

    private func headerMeta(_ about: SeriesAboutInfo) -> String? {
        let parts = [about.status, about.sourceName].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// While the chapter list is on its way, Continue is drawn where it will be, busy, from the saved place, so the row
    /// does not jump when the list arrives.
    private var waitingForChapters: Bool { chapters.isEmpty && !answered && failure == nil }

    private func resumeControl(_ chapter: ExternalChapter?, verb: SeriesResumeVerb, last: LastReadChapter?, waiting: Bool) -> SeriesResumeControl? {
        guard let chapter else {
            guard waiting else { return nil }
            let pendingVerb: SeriesResumeVerb = last == nil ? .start : .resume
            let pendingTitle: String? = last?.finished == false ? last?.title : nil
            let label = SeriesContinueLabel.text(verb: pendingVerb, chapterTitle: pendingTitle)
            return SeriesResumeControl(title: label, accessibilityLabel: "\(label) \(series.title)", busy: true) {}
        }
        let label = SeriesContinueLabel.text(verb: verb, chapterTitle: chapter.name)
        return SeriesResumeControl(title: label, accessibilityLabel: "\(label) \(chapter.name)", busy: opening != nil) { open(chapter) }
    }

    var body: some View {
        // Worked out once per redraw: each walks the chapter list, which can run to thousands of entries, and the page
        // redraws on every download tick.
        let shown = SeriesChapterOrder.displayed(
            chapters, storedNewestFirst: SeriesDetailCapabilities.external.storedNewestFirst, showNewestFirst: !oldestFirst
        )
        let ordered = readingOrder
        let last = lastRead
        let localComics = seriesComics
        let reads = readStatuses(ordered, last: last, library: localComics)
        let resumeTarget = LastReadResume.target(
            ids: ordered.map(\.url), titles: ordered.map(\.name), last: last, isRead: { reads[$0]?.read == .read }
        )
        let resumeChapter = resumeTarget.flatMap { target in chapters.first { $0.url == target.id } }
        let longPress: (() -> Void)? = SeriesDetailCapabilities.external.libraryLongPress ? { changeLibrary() } : nil
        let statuses = downloadStatuses(library: localComics)
        // Whether anything before a row is unread, from one pass over reading order rather than a walk per row: the
        // list can run to thousands of chapters. The chapters themselves are listed only when Mark previous is chosen.
        let place = Dictionary(ordered.enumerated().map { ($1.url, $0) }, uniquingKeysWith: { first, _ in first })
        let firstUnread = ordered.firstIndex { !Self.isDownloadedListing($0) && reads[$0.url]?.read != .read }
        let about = self.about
        let waiting = waitingForChapters
        SeriesDetailView(
            title: series.title,
            author: series.author.isEmpty ? nil : series.author,
            meta: headerMeta(about),
            about: about,
            chapters: shown.map { chapter in
                let read = reads[chapter.url] ?? .unread
                let markable = !Self.isDownloadedListing(chapter)
                var hasPrevious = false
                if markable, let index = place[chapter.url], let firstUnread { hasPrevious = firstUnread < index }
                return SeriesChapterItem(
                    id: chapter.url,
                    title: chapter.name,
                    subtitle: Self.detail(of: chapter),
                    read: read.read,
                    // "Page 14 of 22" while the chapter is part way.
                    progress: read.position?.text,
                    download: downloadState(chapter, status: statuses[chapter.url] ?? .notDownloaded, library: localComics),
                    enabled: opening == nil,
                    opening: opening == chapter,
                    open: { open(chapter) },
                    markRead: markable && read.read != .read ? { markRead([chapter]) } : nil,
                    markPreviousRead: hasPrevious ? { markPreviousRead(before: chapter) } : nil
                )
            },
            heading: SeriesDetailCopy.heading(count: chapters.count),
            showsChapters: !chapters.isEmpty,
            sort: SeriesDetailCapabilities.external.sort
                ? SeriesSortControl(newestFirst: !oldestFirst) { oldestFirst = !$0 } : nil,
            resume: resumeControl(resumeChapter, verb: resumeTarget?.verb ?? .start, last: last, waiting: waiting),
            library: SeriesLibraryControl(
                inLibrary: saved != nil,
                hint: SeriesDetailCopy.libraryHint(inLibrary: saved != nil),
                haptics: true,
                action: changeLibrary,
                longPress: longPress,
                remove: { if let saved { library.remove(saved, context: modelContext) } }
            ),
            // Linked by the source's title, as a Mihon backup's links are.
            tracking: SeriesDetailCapabilities.external.tracking
                ? SeriesTrackingControl(linked: trackers.isLinked(series: series.title)) { showingTracking = true } : nil,
            download: SeriesDetailCapabilities.external.downloads
                ? downloadControl(ordered, reads: reads, statuses: statuses, resumeID: resumeTarget?.id) : nil,
            more: SeriesMoreMenu(
                share: nil,
                openInWebView: seriesBrowserURL.map { fallback -> () -> Void in
                    { Task { browser = BrowserRequest(url: await seriesPageURL(fallback: fallback), packageID: route.pkg) } }
                },
                migrateName: series.title,
                categories: SeriesCategoriesTarget(seriesName: series.title, saved: saved)
            ),
            // The spinner waits for the saved copy: with one there, the list follows in a moment and a spinner would only flash.
            isLoading: waiting && cacheChecked,
            isEmpty: false,
            cover: AnyView(ExternalCover(pkg: route.pkg, source: route.source, url: series.thumbnail_url, fills: true, keep: true)),
            banner: AnyView(failureBanner),
            zoom: zoom,
            readerChapterID: shownReading?.chapter.url ?? reading?.chapter.url,
            // From History, only once the chapter read last is in the list by title: an offline or cached list
            // without it would fall back to another chapter, and opening that would overwrite the saved place.
            autoResume: route.resumes && last.map { last in ordered.contains { $0.name == last.title } } == true,
            genreSearch: genreSearch,
            refresh: { await load(force: true) }
        )
        .navigationTitle(series.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingTracking) { TrackingSheet(series: series.title, novel: false) }
        // Downloads are filed under the source's title, so the downloaded-chapters query follows it.
        // Links go by title too (a Mihon backup's are under the title it had then), so they follow a new one.
        .onChange(of: series.title) { old, title in
            trackers.copyLinks(from: old, to: title)
            retitle(title)
        }
        .externalLibraryDialogs(library)
        .modifier(ReaderCover(comicID: $openComic))
        .onChange(of: openComic) { closed, now in
            if now == nil, let closed { noteCopyRead(closed) }
        }
        .fullScreenCover(item: $reading, onDismiss: { shownReading = nil; chapterShift = nil }) { original in
            let item = shownReading ?? original
            RemoteReaderView(
                cache: ExternalChapterDownload.cacheKey(pkg: route.pkg, source: route.source, chapter: item.chapter),
                count: item.count, start: item.start,
                fetch: { [pages = item.pages, files = item.files] index in
                    if let files { return try Data(contentsOf: files[index]) }
                    guard let pages else { throw ExternalSourceError(message: "This chapter has no pages.") }
                    return try await pages.image(at: index)
                },
                save: { _ in },
                finished: { [trackers = trackers, title = item.chapter.name, series = series.title] in
                    Task { await trackers.recordFinished(title: title, series: series) }
                },
                visit: { [chapter = item.chapter, count = item.count] page in recordRead(chapter, page: page, pageCount: count) },
                errorTitle: "Couldn't load from this source",
                title: item.chapter.name, series: route.series.title,
                modeKey: "external:\(route.pkg):\(route.source):\(route.series.url)",
                hints: readingHints,
                // Finishing the chapter (the end card, or a pull past the last page) marks this one chapter read, and
                // sends it to the trackers the series is linked to.
                chapters: externalChapterLinks, chapterID: item.chapter.url, recordsRead: true,
                syncsTracking: trackers.isLinked(series: series.title),
                onOpenChapter: { id, motion in try await openNeighbor(id, motion: motion) },
                preloadChapter: { preload($0) },
                arriving: chapterShift != nil, arrivalMotion: chapterShift ?? .forward
            )
            .id(item.chapter.url)
            .readerZoom(in: zoom)
        }
        .inAppBrowser($browser) {
            let chapter = failedChapter
            Task {
                await load(force: true)
                if let chapter { open(chapter) }
            }
        }
        .task { await load() }
        // The Library refresh saved a new answer for this series while the page was open.
        .onChange(of: ExternalSeriesRefreshed.shared.version(of: refreshKey)) { showRefreshed() }
        .task {
            guard route.baseURL.isEmpty else { return }
            let infos = (try? await ExternalSources.adapter(route.pkg).sources()) ?? []
            resolvedBase = infos.first { $0.index == route.source }?.baseURL ?? ""
        }
    }

    @ViewBuilder private var failureBanner: some View {
        if let failure {
            Group {
                if failure.isOffline {
                    HStack {
                        Label(failure.message, systemImage: "wifi.slash").foregroundStyle(Theme.secondary)
                        ExternalErrorDetailsButton(error: failure)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if failure.checkURL != nil {
                    SourceLoadFailure(error: failure, prominent: false) {
                        if let chapter = failedChapter { open(chapter) } else { Task { await load(force: true) } }
                    } browse: { browser = BrowserRequest(url: $0, packageID: route.pkg) }
                } else {
                    HStack {
                        Label(failure.message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.secondary)
                        ExternalErrorDetailsButton(error: failure)
                    }
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 12)
        }
    }

    private var externalChapterLinks: [ReaderChapterLink] {
        let library = seriesComics
        let statuses = downloadStatuses(library: library)
        let oldestFirst = SeriesChapterOrder.readingOrder(
            chapters, storedNewestFirst: SeriesDetailCapabilities.external.storedNewestFirst
        )
        return oldestFirst.map { chapter in
            let local = library[DownloadItem.stem(of: chapter.name)]
            return ReaderChapterLink(
                id: chapter.url, title: chapter.name, pageCount: local?.pageCount ?? 0,
                dateText: ChapterCatalog.uploaded(chapter.date_upload),
                downloaded: statuses[chapter.url] == .downloaded,
                coverURL: local.flatMap { LibraryFiles.pageURL(id: $0.id, file: $0.coverFileName) }
            )
        }
    }

    /// The page `chapter` was left on part way, else the first page. The chapter read last also reopens at its page
    /// when it was read before and is being read again.
    private func startPage(of chapter: ExternalChapter) -> Int {
        guard let record else { return 0 }
        if let position = record.externalChapterLog.status(of: chapter.url).position { return position.page }
        guard let last = lastRead, !last.finished,
              LastReadResume.index(of: last, in: readingOrder.map(\.name)) == readingOrder.firstIndex(of: chapter) else { return 0 }
        return record.lastPage
    }

    /// The same page fetch `open` uses, then the reader swaps to that chapter.
    private func openNeighbor(_ id: String, motion: ChapterMotion) async throws {
        guard let chapter = chapters.first(where: { $0.url == id }) else {
            throw ExternalSourceError(message: "That chapter isn't available.")
        }
        if let files = downloadedFiles(chapter) {
            chapterShift = motion
            shownReading = ExternalReading(chapter: chapter, pages: nil, files: files)
            return
        }
        let pages: ExternalChapterPages
        if preloaded.chapter == chapter, let list = await preloaded.list?.value {
            pages = list
        } else {
            pages = try await ExternalChapterPages.open(pkg: route.pkg, source: route.source, chapter: chapter)
        }
        failure = nil
        chapterShift = motion
        shownReading = ExternalReading(chapter: chapter, pages: pages)
    }

    /// Fetches the next chapter's page list and its first pages into the reader's cache folder while the reader is a few
    /// pages from the end, as Mihon preloads the next chapter. Moving on then shows it at once instead of waiting for
    /// the list and a page from the source (about half a second on Asura Scans). It costs the site one list and
    /// `preloadPages` pages the reader would have asked for anyway, unless the reading stops here. A failure is left
    /// for the swap itself to meet and report.
    private func preload(_ id: String) {
        guard let chapter = chapters.first(where: { $0.url == id }), downloadedFiles(chapter) == nil else { return }
        let (pkg, source) = (route.pkg, route.source)
        let cache = ExternalChapterDownload.cacheKey(pkg: pkg, source: source, chapter: chapter)
        let list = Task { try? await ExternalChapterPages.open(pkg: pkg, source: source, chapter: chapter) }
        preloaded.chapter = chapter
        preloaded.list = list
        Task {
            guard let pages = await list.value else { return }
            for index in 0..<min(Self.preloadPages, pages.count) {
                let file = RemoteReaderView.pageFile(cache: cache, index: index)
                let have = await Task.detached(priority: .utility) { FileManager.default.fileExists(atPath: file.path) }.value
                guard !have, let data = try? await pages.image(at: index) else { continue }
                // Written as the reader writes its own pages: off the main thread, whole or not at all.
                await Task.detached(priority: .utility) {
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? data.write(to: file, options: .atomic)
                }.value
            }
        }
    }

    /// Pages of the next chapter fetched ahead: a webtoon screen shows about two strips.
    private static let preloadPages = 2

    /// The downloaded copy of `chapter`, when it is in the Library.
    private func downloadedComic(_ chapter: ExternalChapter) -> ComicRecord? {
        guard let comic = seriesComics[DownloadItem.stem(of: chapter.name)], LibraryFiles.hasFiles(id: comic.id) else { return nil }
        return comic
    }

    /// The page files of the downloaded copy, in order; nil when it is not on this device or is not a comic.
    private func downloadedFiles(_ chapter: ExternalChapter) -> [URL]? {
        guard let comic = downloadedComic(chapter), let manifest = try? LibraryFiles.readManifest(id: comic.id) else { return nil }
        let files = manifest.pages.compactMap { LibraryFiles.pageURL(id: comic.id, file: $0.file) }
        return files.isEmpty || files.count != manifest.pages.count ? nil : files
    }

    /// Gets the chapter's page list (the saved one when it was opened before), then shows the reader; the row spins meanwhile.
    private func open(_ chapter: ExternalChapter) {
        guard opening == nil else { return }
        // A downloaded chapter opens from the device: no request, so it works without a connection.
        if let comic = downloadedComic(chapter) {
            recordRead(chapter, page: comic.lastPage, pageCount: comic.pageCount)
            openComic = comic.id
            return
        }
        opening = chapter
        Task {
            do {
                let pages = try await ExternalChapterPages.open(pkg: route.pkg, source: route.source, chapter: chapter)
                failure = nil
                failedChapter = nil
                reading = ExternalReading(chapter: chapter, pages: pages, start: startPage(of: chapter))
            } catch {
                // A replaced load is not a failure. A real one, including a bot check, stays on the page.
                if LoadFailure.reason(error) != nil {
                    failure = .of(error)
                    failedChapter = chapter
                }
            }
            opening = nil
        }
    }

    /// Every chapter's download state by chapter URL, in one pass: the queue is indexed once instead of searched end to
    /// end for each chapter, twice per redraw, and the page redraws on every download tick.
    private func downloadStatuses(library: [String: ComicRecord]) -> [String: ChapterDownloadStatus] {
        let queued = Dictionary(downloads.state.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var statuses: [String: ChapterDownloadStatus] = [:]
        statuses.reserveCapacity(chapters.count)
        for chapter in chapters {
            let item = queued[ExternalChapterDownload.id(pkg: route.pkg, source: route.source, chapter: chapter)]
            // A dictionary lookup, not a set of the whole library built again for every chapter row.
            let stem = DownloadItem.stem(of: chapter.name)
            statuses[chapter.url] = DownloadQueueState.status(of: item, stem: stem, library: library[stem] == nil ? [] : [stem])
        }
        return statuses
    }

    private func downloadState(_ chapter: ExternalChapter, status: ChapterDownloadStatus, library: [String: ComicRecord]) -> SeriesChapterDownload {
        let offer = SeriesDownloadOffer.offer(sourceDownloads: SeriesDetailCapabilities.external.downloads, canFetch: true, status: status)
        switch offer {
        case .hidden:
            return .unavailable
        case .ready:
            return .ready { download([chapter]) }
        case .busy:
            return .busy
        case .done:
            return .done(open: library[DownloadItem.stem(of: chapter.name)].map { comic -> () -> Void in { openComic = comic.id } })
        }
    }

    /// Downloading a chapter keeps its series: one not in the Library is saved there first.
    private func download(_ chapters: [ExternalChapter]) {
        guard !chapters.isEmpty else { return }
        if saved == nil {
            library.addForDownload(series, pkg: route.pkg, source: route.source, chapterCount: self.chapters.count, context: modelContext)
        }
        downloads.add(chapters, series: series.title, pkg: route.pkg, source: route.source, importer: importer, context: modelContext)
    }

    /// Next 1, 5 and 10, All unread and All, in reading order. Read means that chapter itself was read; Next counts
    /// from the chapter Continue opens.
    private func downloadControl(
        _ ordered: [ExternalChapter], reads: [String: ChapterReadStatus], statuses: [String: ChapterDownloadStatus],
        resumeID: String?
    ) -> SeriesDownloadControl {
        let candidates = ordered.map {
            SeriesDownloadCandidate(id: $0.url, read: reads[$0.url]?.read ?? .unread, status: statuses[$0.url] ?? .notDownloaded)
        }
        return SeriesDownloadControl(rows: SeriesDownloadPick.availability(in: candidates, resumeID: resumeID)) { scope in
            let ids = Set(SeriesDownloadPick.ids(scope, in: candidates, resumeID: resumeID))
            download(ordered.filter { ids.contains($0.url) })
        }
    }

    /// This series' downloaded chapters as source chapters, oldest import last, for when the source can't be reached.
    private var downloadedChapters: [ExternalChapter] {
        seriesComics.values
            .filter { $0.contentTypeRaw.isEmpty && LibraryFiles.hasFiles(id: $0.id) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedDescending }
            .map { ExternalChapter(name: $0.title, url: Self.downloadedListingPrefix + $0.id.uuidString, date_upload: 0, scanlator: "") }
    }

    /// Scanlator and upload date, whichever the source gave; nil with neither.
    @MainActor private static func detail(of chapter: ExternalChapter) -> String? {
        let date = ChapterUploadText.text(chapter.date_upload)
        let parts = [chapter.scanlator, date].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var refreshKey: String { SavedSeries.externalKey(pkg: route.pkg, source: route.source, url: route.series.url) }

    /// The copy the Library refresh just saved, in place of the one on screen. Only what differs is set, so an
    /// unchanged list doesn't redraw.
    private func showRefreshed() {
        guard let update = ExternalOfflineCache.rememberedUpdate(pkg: route.pkg, source: route.source, seriesURL: route.series.url)
        else { return }
        if series != update.manga { series = update.manga }
        if chapters != update.chapters { chapters = update.chapters }
        // The source answered, so a failed list load no longer stands; a chapter that failed to open still does.
        if failedChapter == nil { failure = nil }
        // On screen, so none of them is new on the Library cover, as when the page loads them.
        if !chapters.isEmpty { saved?.markChaptersSeen() }
    }

    /// Shows the saved copy, then asks the source only when `force` (a pull, Try again, a passed bot check), when nothing
    /// was saved, or when the saved list is older than `CacheFreshness.maxAge`. An answer the saved copy already holds
    /// changes nothing on screen.
    private func load(force: Bool = false) async {
        // What the source said last time shows straight away, and is all there is offline. It is read and decoded off
        // the main thread, so the page slides in at once; the list follows a moment later.
        let (pkg, source, url) = (route.pkg, route.source, route.series.url)
        let stored = await Task.detached(priority: .userInitiated) {
            ExternalOfflineCache.saved(pkg: pkg, source: source, seriesURL: url)
        }.value
        if chapters.isEmpty, let stored {
            series = stored.update.manga
            chapters = stored.update.chapters
        }
        cacheChecked = true
        // The page shows the chapters, the ones the Library refresh found included (it saves them to this copy), so
        // none of them is new on the Library cover any more. Before the freshness check: a recent copy asks nothing.
        if !chapters.isEmpty { saved?.markChaptersSeen() }
        defer { answered = true }
        // A recent saved list is the list, unless it has no chapters. A stale one stays on screen while the source is
        // asked: no spinner, and the chapters change only if the answer differs.
        guard chapters.isEmpty || CacheFreshness.needsRefresh(fetchedAt: stored?.stamp?.fetchedAt, forced: force) else { return }
        do {
            // The saved chapters go along; the adapter makes a repeat request wait for the one already running.
            let answer = try await ExternalSeriesRefresh.run(pkg: pkg, source: source, series: route.series, known: chapters)
            // Compared with what is on screen, not only with the saved copy: the Updates refresh may have saved this
            // answer already while the page showed the older list.
            if series != answer.update.manga { series = answer.update.manga }
            if chapters != answer.update.chapters { chapters = answer.update.chapters }
            // A no-op when the Library entry already matches; an entry added from Browse gets the source's details here.
            saved?.refreshExternal(answer.update.manga, chapterCount: answer.update.chapters.count)
            failure = nil
            failedChapter = nil
        } catch {
            if LoadFailure.reason(error) != nil {
                failure = .of(error)
                failedChapter = nil
                // Nothing saved yet (a series opened before this cache existed): the downloaded chapters are the list.
                if chapters.isEmpty { chapters = downloadedChapters }
            }
        }
    }
}

/// Upload dates as chapter rows show them. The series page labels every chapter on each redraw, and formatting a date
/// costs far more than a lookup, so each date is formatted once.
@MainActor
private enum ChapterUploadText {
    private static var known: [Int64: String] = [:]

    /// "Mar 4, 2025" for a time in milliseconds; empty when the source gave none.
    static func text(_ milliseconds: Int64) -> String {
        guard milliseconds > 0 else { return "" }
        if let text = known[milliseconds] { return text }
        if known.count >= 4096 { known.removeAll(keepingCapacity: true) }
        let text = Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1000).formatted(date: .abbreviated, time: .omitted)
        known[milliseconds] = text
        return text
    }
}

/// A source that failed to load. A bot check offers the browser; every other failure keeps Try again and Details.
struct SourceLoadFailure: View {
    let error: ExternalSourceError
    var prominent: Bool
    /// Where "Open in browser" goes for a block the bridge did not mark as a bot check.
    var blockingURL: URL? = nil
    var retry: () -> Void
    var browse: (URL) -> Void

    var body: some View {
        if let url = error.checkURL {
            if prominent {
                WebCheckNeeded(retry: retry) { browse(url) }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Label("This site wants to check you're human", systemImage: "checkmark.shield")
                        .foregroundStyle(Theme.secondary)
                    HStack {
                        Button("Open in browser") { browse(url) }.accentButton()
                        Button("Try again", action: retry)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if prominent {
            ContentUnavailableView {
                Label("Couldn’t load", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.message).lineLimit(3)
            } actions: {
                Button("Try again", action: retry).accentButton()
                if error.message.hasPrefix("This site is blocking"), let url = blockingURL {
                    Button("Open in browser") { browse(url) }
                }
                ExternalErrorDetailsButton(error: error)
            }
        } else {
            HStack {
                Label(error.message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.secondary)
                ExternalErrorDetailsButton(error: error)
            }
        }
    }
}

/// Shows a source failure's technical detail on request; nothing when there is none.
struct ExternalErrorDetailsButton: View {
    let error: ExternalSourceError
    @State private var shown = false

    var body: some View {
        if let detail = error.detail {
            Button("Details") { shown = true }
                .alert("Details", isPresented: $shown) {
                    Button("Copy") { UIPasteboard.general.string = detail }
                    Button("OK", role: .cancel) {}
                } message: { Text(detail) }
        }
    }
}

/// One package's answer to a Browse search.
struct ExternalSearchGroup: Identifiable, Sendable {
    let package: ExternalPackage
    var source = 0
    var baseURL = ""
    var items: [ExternalSeries] = []
    var failure: ExternalSourceError?
    var error: String? { failure?.message }
    var id: String { package.pkg }
}

enum ExternalBrowseSearch {
    /// Searches the first source of every package at once and hands `update` the groups so far, in package order, as each
    /// package answers; a package that fails or hangs reports its own error.
    // shortcut: only a package's first source (language) is searched; add a per-language choice if that proves too narrow.
    static func run(_ term: String, in packages: [ExternalPackage], update: @escaping @MainActor ([ExternalSearchGroup]) -> Void) async {
        let order = packages.map(\.pkg)
        await withTaskGroup(of: ExternalSearchGroup.self) { tasks in
            for package in packages { tasks.addTask { await search(term, in: package) } }
            var groups: [ExternalSearchGroup] = []
            // Every package gets a section, "No results found" included, so it is clear which sources were searched.
            for await group in tasks {
                groups.append(group)
                groups.sort { (order.firstIndex(of: $0.id) ?? .max) < (order.firstIndex(of: $1.id) ?? .max) }
                await update(groups)
            }
        }
    }

    private static func search(_ term: String, in package: ExternalPackage) async -> ExternalSearchGroup {
        var group = ExternalSearchGroup(package: package)
        do {
            let adapter = await ExternalSources.adapter(package.pkg)
            let infos = try await adapter.sources()
            group.source = infos.first?.index ?? 0
            group.baseURL = infos.first { $0.index == group.source }?.baseURL ?? ""
            group.items = try await adapter.search(source: group.source, page: 1, query: term).mangas
        } catch {
            if LoadFailure.reason(error) != nil { group.failure = .of(error) }
        }
        return group
    }
}

/// The chapter fetched ahead for a series page (`ExternalSeriesDetail.preload`) and its page list on the way. A swap
/// that comes before the list has arrived waits for this fetch instead of asking the source a second time.
@MainActor
final class ExternalChapterPreload {
    var chapter: ExternalChapter?
    var list: Task<ExternalChapterPages?, Never>?
}
