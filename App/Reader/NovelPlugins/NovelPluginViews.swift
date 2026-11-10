import ReaderCore
import SwiftData
import SwiftUI

struct NovelPluginSourceRoute: Hashable {
    let pluginID: String
    let name: String
    var icon: URL?
    /// Open on a search for this instead of a list: a genre held on one of the plugin's novel pages.
    var query = ""
}

struct NovelPluginNovelRoute: Hashable {
    let pluginID: String
    let novel: NovelPluginNovel
    /// Pushed from History: open the Continue chapter once every page of the chapter list is in.
    var resumes = false
}

// MARK: Library entries

/// A novel from a plugin, kept as a SavedSeries: `externalPkg` is "lnreader:<plugin id>", `seriesID` the novel's path,
/// `externalSeries` the novel as the plugin listed it. Position is the chapter (`lastChapter`, 1-based, and
/// `lastChapterTitle`) plus `lastProgression` inside it.
extension SavedSeries {
    var novelPluginRoute: NovelPluginNovelRoute? {
        guard let pluginID = NovelPlugins.pluginID(fromPackage: externalPkg) else { return nil }
        let novel = externalSeries.flatMap { try? JSONDecoder().decode(NovelPluginNovel.self, from: $0) }
            ?? NovelPluginNovel(name: title, path: seriesID, cover: thumbnailURL)
        return NovelPluginNovelRoute(pluginID: pluginID, novel: novel)
    }

    static func findNovelPlugin(_ context: ModelContext, pluginID: String, path: String) -> SavedSeries? {
        let package = NovelPlugins.package(pluginID)
        let all = (try? context.fetch(FetchDescriptor<SavedSeries>(predicate: #Predicate { $0.seriesID == path }))) ?? []
        return all.first { $0.externalPkg == package }
    }

    /// The entry for this novel, created outside the Library when there is none yet.
    static func novelPluginEntry(_ context: ModelContext, pluginID: String, novel: NovelPluginNovel) -> SavedSeries {
        if let found = findNovelPlugin(context, pluginID: pluginID, path: novel.path) { return found }
        let entry = SavedSeries(serverID: UUID(), seriesID: novel.path, title: novel.name, thumbnailURL: novel.cover)
        entry.serverID = nil
        entry.externalPkg = NovelPlugins.package(pluginID)
        entry.contentType = .novel
        entry.externalSeries = try? JSONEncoder().encode(novel)
        context.insert(entry)
        return entry
    }

    /// Saves the novel to the Library, in `categoryID` (nil for none), or brings back one that was removed. The novel's
    /// page and a hold in its source's grid both add through here.
    @discardableResult
    static func addNovelPlugin(
        _ context: ModelContext, pluginID: String, novel: NovelPluginNovel, chapterCount: Int = 0, categoryID: String? = nil
    ) -> SavedSeries {
        let saved = novelPluginEntry(context, pluginID: pluginID, novel: novel)
        saved.inLibrary = true
        saved.addedAt = .now
        saved.categoryID = categoryID
        saved.title = novel.name
        saved.thumbnailURL = novel.cover
        if chapterCount > 0 { saved.chapterCount = chapterCount }
        try? context.save()
        return saved
    }

    /// Notes where the reader is on `entry` (made with `novelPluginEntry` on first use). Skipped in incognito, like
    /// every other reading record.
    func recordNovelPlugin(chapters: [NovelPluginChapter], location: NovelLocation) {
        guard Privacy.recordsProgress, chapters.indices.contains(location.chapter) else { return }
        let entry = self
        // Every property set tells the views observing this entry (the novel's page behind the reader, the Library)
        // to redraw, so only what changed is written, and the read time only on a new chapter or once a minute.
        let chapterChanged = entry.lastChapter != location.chapter + 1
        if chapterChanged { entry.lastChapter = location.chapter + 1 }
        if entry.chapterCount != chapters.count { entry.chapterCount = chapters.count }
        entry.markChaptersSeen()
        let title = chapters[location.chapter].name
        if entry.lastChapterTitle != title { entry.lastChapterTitle = title }
        if entry.lastProgression != location.progression { entry.lastProgression = location.progression }
        if entry.lastPage != 0 { entry.lastPage = 0 }
        if chapterChanged || entry.lastReadAt.map({ Date.now.timeIntervalSince($0) > 60 }) ?? true { entry.lastReadAt = .now }
    }

    /// Where reading resumes in `chapters`: the saved chapter, found by title first since lists shift as chapters are added.
    func novelPluginLocation(in chapters: [NovelPluginChapter]) -> NovelLocation? {
        guard lastReadAt != nil,
              let index = NovelPluginChapter.resumeIndex(in: chapters, title: lastChapterTitle, position: lastChapter) else { return nil }
        return NovelLocation(chapter: index, progression: lastProgression)
    }
}

// MARK: Covers

/// A cover from a plugin: a link fetched with the headers the plugin asks for (a Referer, usually), or a data URL.
struct NovelPluginCover: View {
    let pluginID: String
    let url: String?
    var fills = false
    var radius: CGFloat = Theme.coverRadius
    @State private var image: UIImage?
    private static let maxBytes = 5 * 1024 * 1024

    private var key: String? { url.map { "novel:\(pluginID):\($0)" } }

    var body: some View {
        // A cover already in memory draws on the first frame, so scrolling back never flashes the placeholder.
        let shown = image ?? key.flatMap { RemoteCoverCache.image(for: $0) }
        let tile = Rectangle().fill(.quaternary)
            .overlay { if let shown { Image(uiImage: shown).resizable().scaledToFill() } }
        Group {
            if fills {
                tile.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                tile.aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
        }
        .publishesCover(shown)
        .accessibilityHidden(true)
        .task(id: url) {
            image = nil
            guard let url, !url.isEmpty else { return }
            let key = "novel:\(pluginID):\(url)"
            if let cached = RemoteCoverCache.image(for: key) { image = cached; return }
            guard let data = await Self.bytes(url, pluginID: pluginID, key: key),
                  let loaded = await RemoteCoverCache.decode(data, key: key), !Task.isCancelled else { return }
            image = loaded
        }
    }

    /// The cover's bytes: the copy on disk when it was fetched before, else the source's, which is then kept on disk.
    private static func bytes(_ text: String, pluginID: String, key: String) async -> Data? {
        if let kept = await Task.detached(priority: .userInitiated, operation: { NovelCoverStore.read(key) }).value { return kept }
        guard let data = await load(text, pluginID: pluginID) else { return nil }
        if !text.hasPrefix("data:") { Task.detached(priority: .utility) { NovelCoverStore.save(data, key: key) } }
        return data
    }

    /// The cover's bytes; decoding happens off the main thread in `RemoteCoverCache`.
    private static func load(_ text: String, pluginID: String) async -> Data? {
        if text.hasPrefix("data:image/"), let comma = text.firstIndex(of: ","),
           let data = Data(base64Encoded: String(text[text.index(after: comma)...]), options: .ignoreUnknownCharacters) {
            return data
        }
        guard let url = NovelPluginRepo.webURL(text), !NovelPluginFetch.isLocal(url) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        // The headers saved when the plugin last loaded: a grid of covers doesn't start its web view to ask.
        let saved = await Task.detached(priority: .userInitiated, operation: { NovelPlugins.savedDescriptor(pluginID) }).value
        let headers: [String: String]?
        if let saved { headers = saved.imageHeaders } else { headers = try? await NovelPluginRuntime.shared.descriptor(pluginID).imageHeaders }
        for (key, value) in headers ?? [:] { request.setValue(value, forHTTPHeaderField: key) }
        // The plugin's own session: its headers and cookies never reach the app's shared jar.
        guard let (data, response) = try? await NovelPluginFetch.session(for: pluginID).data(for: request, delegate: LocalRedirectGuard()),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= maxBytes else { return nil }
        return data
    }
}

/// Plugin novel covers kept on disk, so a cover seen before shows without a request. Under Caches, so the system can
/// reclaim them.
enum NovelCoverStore {
    private static func file(_ key: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NovelCovers", isDirectory: true)
            .appendingPathComponent(NovelChapterStore.hash(key), isDirectory: false)
    }

    static func read(_ key: String) -> Data? { try? Data(contentsOf: file(key)) }

    static func save(_ data: Data, key: String) {
        let url = file(key)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: Repository

/// The plugins one novel repository lists, with Install, Update and Uninstall.
struct NovelPluginRepoView: View {
    let repo: ExternalRepoRecord
    @Environment(\.modelContext) private var context
    @Query private var installed: [InstalledNovelPluginRecord]
    @State private var items: [NovelPluginItem]?
    @State private var error: String?
    @State private var language: String?
    @State private var query = ""
    @State private var working: Set<String> = []
    @State private var failure: String?

    var body: some View {
        List {
            if let items {
                let languages = NovelPluginRepo.languages(items)
                if languages.count > 1 {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                chip("All", tag: nil)
                                ForEach(languages, id: \.self) { chip($0, tag: $0) }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                    }
                }
                let shown = items.filter {
                    (language == nil || $0.language == language) && (query.isEmpty || $0.name.localizedStandardContains(query))
                }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                if shown.isEmpty && !query.isEmpty {
                    ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
                }
                Section {
                    ForEach(shown) { item in
                        HStack(spacing: 12) {
                            SourceIcon(url: item.iconURL, name: item.name)
                            VStack(alignment: .leading) {
                                Text(item.name)
                                Text([item.language, item.version].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.footnote)
                                    .foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                            trailing(for: item)
                        }
                        .swipeActions {
                            if let record = record(for: item) {
                                Button("Uninstall", role: .destructive) { NovelPlugins.uninstall(record, in: context) }
                            }
                        }
                        .contextMenu {
                            if let record = record(for: item) {
                                Button("Uninstall", systemImage: "trash", role: .destructive) { NovelPlugins.uninstall(record, in: context) }
                            }
                        }
                    }
                } footer: {
                    Text("Novel sources are scripts made by third parties. They run in a sandbox and reach the web only through Reader.")
                }
                .listRowBackground(Theme.groupedRow)
            } else if let error {
                ContentUnavailableView("Couldn’t load", systemImage: "wifi.exclamationmark", description: Text(error))
                    .listRowBackground(Theme.groupedRow)
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .themedList()
        .navigationTitle(repo.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search sources")
        .alert("Couldn’t install", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: {
            Text(failure ?? "")
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        NovelPlugins.pruneMissing(installed, in: context)
        guard let url = URL(string: repo.url) else { return }
        do {
            let fresh = try await NovelPlugins.loadRepo(url)
            items = fresh
            error = nil
            repo.apply(novelPlugins: fresh)
            NovelPlugins.noteUpdates(from: fresh, repoURL: repo.url, in: context)
        } catch { self.error = error.localizedDescription }
    }

    private func record(for item: NovelPluginItem) -> InstalledNovelPluginRecord? { installed.first { $0.pluginID == item.id } }

    @ViewBuilder
    private func trailing(for item: NovelPluginItem) -> some View {
        let record = record(for: item)
        if working.contains(item.id) {
            ProgressView().accessibilityLabel("Installing")
        } else if let record, record.repoURL != repo.url {
            Text("Installed from another repository").font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.trailing)
        } else if let record, !item.isUpdate(over: record.version) {
            Text("Installed · \(record.version)").font(.footnote).foregroundStyle(Theme.secondary)
        } else {
            Button(record == nil ? "Install" : "Update") { install(item) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("install-novel-\(item.id)")
        }
    }

    private func install(_ item: NovelPluginItem) {
        working.insert(item.id)
        Task {
            defer { working.remove(item.id) }
            do { try await NovelPlugins.install(item, from: repo, in: context) } catch { failure = error.localizedDescription }
        }
    }

    private func chip(_ title: String, tag: String?) -> some View {
        Button(title) { language = tag }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .foregroundStyle(language == tag ? Theme.label : Theme.secondary)
            .background(language == tag ? Theme.raised : .clear, in: Capsule())
            .buttonStyle(.plain)
    }
}

// MARK: Source

/// A plugin's Popular or Latest list, or its search results, as a cover grid that loads more as it scrolls.
struct NovelPluginSourceView: View {
    let route: NovelPluginSourceRoute
    @State private var items: [NovelPluginNovel] = []
    @State private var page = 1
    @State private var hasNext = false
    @State private var loading = false
    @State private var failure: String?
    @State private var text = ""
    @State private var term = ""
    @State private var latest = false
    @State private var generation = 0
    @State private var site: URL?
    @State private var library = ExternalLibraryController()
    @Environment(\.openURL) private var openURL
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<SavedSeries> { $0.inLibrary && $0.externalPkg != nil }) private var savedSeries: [SavedSeries]

    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The Library's grid, so covers keep their size and line up with the page margin when one is added.
    private var columns: [GridItem] { Theme.coverGridColumns(sizeClass, alignment: .top) }

    init(route: NovelPluginSourceRoute) {
        self.route = route
        let query = route.query.trimmingCharacters(in: .whitespaces)
        _text = State(initialValue: query)
        _term = State(initialValue: query)
    }

    var body: some View {
        let package = NovelPlugins.package(route.pluginID)
        let saved = Dictionary(
            savedSeries.filter { $0.externalPkg == package }.map { ($0.seriesID, $0) }, uniquingKeysWith: { first, _ in first }
        )
        ScrollView {
            LazyVGrid(columns: columns, spacing: Theme.gridRowGap) {
                ForEach(items) { novel in
                    let entry = saved[novel.path]
                    NavigationLink(value: NovelPluginNovelRoute(pluginID: route.pluginID, novel: novel)) {
                        VStack(alignment: .leading, spacing: 6) {
                            NovelPluginCover(pluginID: route.pluginID, url: novel.cover).libraryBadge(entry != nil)
                            Text(novel.name).font(.footnote).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .libraryHold(saved: entry != nil, style: .coverPress) {
                        library.toggleNovel(novel, pluginID: route.pluginID, saved: entry, context: context)
                    }
                    .onAppear { if novel == items.last, hasNext, !loading { Task { await load(reset: false) } } }
                }
            }
            .padding(.horizontal, Theme.margin)
            if loading { ProgressView().frame(maxWidth: .infinity).padding() }
        }
        .externalLibraryDialogs(library)
        .overlay { status }
        .themedPage()
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search \(route.name)")
        .onSubmit(of: .search) {
            term = text.trimmingCharacters(in: .whitespaces)
            Task { await load(reset: true) }
        }
        .onChange(of: text) { _, new in
            if new.isEmpty, !term.isEmpty { term = ""; Task { await load(reset: true) } }
        }
        .toolbar {
            // One compact menu, like the manga sources: a toolbar menu Picker stretches across the bar.
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("List", selection: $latest) {
                        Text("Popular").tag(false)
                        Text("Latest").tag(true)
                    }
                    if let site {
                        Divider()
                        Button("Open in browser", systemImage: "safari") { openURL(site) }
                    }
                } label: {
                    FeedMenuLabel(title: latest ? "Latest" : "Popular")
                }
                .accessibilityLabel("List")
                .accessibilityValue(latest ? "Latest" : "Popular")
                .accessibilityIdentifier("novel-plugin-feed")
            }
        }
        .onChange(of: latest) { _, _ in Task { await load(reset: true) } }
        .task {
            // Coming back from a novel keeps the list and the scroll place instead of loading page 1 again.
            guard items.isEmpty else { return }
            site = (try? await NovelPluginRuntime.shared.descriptor(route.pluginID)).flatMap { NovelPluginRepo.webURL($0.site) }
            await load(reset: true)
        }
    }

    @ViewBuilder
    private var status: some View {
        if let failure, items.isEmpty {
            ContentUnavailableView {
                Label("Couldn’t load", systemImage: "exclamationmark.triangle")
            } description: {
                Text(failure)
            } actions: {
                Button("Try again") { Task { await load(reset: true) } }.accentButton()
            }
        } else if !loading && items.isEmpty && generation > 0 {
            if term.isEmpty { ContentUnavailableView("Nothing here", systemImage: "books.vertical") } else { ContentUnavailableView.search(text: term) }
        }
    }

    private func load(reset: Bool) async {
        if reset { page = 1; items = []; hasNext = false }
        generation += 1
        let mine = generation
        loading = true
        failure = nil
        defer { if mine == generation { loading = false } }
        do {
            let runtime = NovelPluginRuntime.shared
            let result = term.isEmpty
                ? try await runtime.popular(route.pluginID, page: page, latest: latest)
                : try await runtime.search(route.pluginID, term: term, page: page)
            guard mine == generation else { return }
            let known = Set(items.map(\.path))
            let fresh = result.filter { !known.contains($0.path) }
            items += fresh
            // Plugins say nothing about further pages; a page with nothing new is the end.
            hasNext = !fresh.isEmpty
            page += 1
        } catch {
            guard mine == generation else { return }
            failure = error.localizedDescription
        }
    }
}

// MARK: Novel

/// The novel's Library entry while the reader is open, found or made on the first progress event.
@MainActor
private final class EntryCache {
    var entry: SavedSeries?
    init(_ entry: SavedSeries?) { self.entry = entry }
}

/// The chapters one reading session finished, kept across the reader's position updates.
private final class FinishLog {
    var finishes = NovelChapterFinishes()
}

/// Where the reader opens: a chapter and how far into it.
private struct NovelPluginReading: Identifiable {
    let location: NovelLocation
    var id: String { "\(location.chapter)" }
}

/// A plugin novel's page: details, the chapter list (every page of it), Start or Continue, and Add to Library.
struct NovelPluginNovelView: View {
    let route: NovelPluginNovelRoute
    @State private var detail: NovelPluginDetail?
    @State private var chapters: [NovelPluginChapter] = []
    @State private var loadingPages = false
    @State private var failure: String?
    @State private var newestFirst = false
    @State private var reading: NovelPluginReading?
    @State private var sourceName = ""
    /// The page drawn from the copy saved last time, while the source is asked again.
    @State private var showingCached = false
    @State private var library = ExternalLibraryController()
    @State private var showingTracking = false
    @Namespace private var zoom
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @Environment(Trackers.self) private var trackers
    /// This novel's stored entries, not every saved series from every source.
    @Query private var savedPlugins: [SavedSeries]

    init(route: NovelPluginNovelRoute) {
        self.route = route
        let path = route.novel.path
        _savedPlugins = Query(filter: #Predicate<SavedSeries> { $0.seriesID == path && $0.externalPkg != nil })
    }

    private var entry: SavedSeries? {
        let package = NovelPlugins.package(route.pluginID)
        return savedPlugins.first { $0.externalPkg == package && $0.seriesID == route.novel.path }
    }

    private var novel: NovelPluginNovel {
        guard let detail else { return route.novel }
        return NovelPluginNovel(
            name: detail.name.isEmpty ? route.novel.name : detail.name, path: route.novel.path, cover: detail.cover ?? route.novel.cover
        )
    }

    private var downloads: NovelDownloads { .shared }
    private var novelKey: String { NovelChapterStore.novelKey(pluginID: route.pluginID, novelPath: route.novel.path) }

    /// Opened from History, Continue is pressed only when the chapter read last is in the list by title (by its saved
    /// position only for entries that never kept a title). Otherwise Continue is Start, and pressing it for the reader
    /// would overwrite the saved place.
    private func lastReadIsLoaded(entry: SavedSeries?, location: NovelLocation?) -> Bool {
        guard location != nil else { return false }
        guard let title = entry?.lastChapterTitle else { return true }
        return chapters.contains { $0.name == title }
    }

    var body: some View {
        // Worked out once per redraw: each walks the chapter list, which runs to thousands of entries.
        let entry = self.entry
        let resumeLocation = entry?.novelPluginLocation(in: chapters)
        let current = resumeLocation?.chapter
        let progress = progressText(resumeLocation)
        let key = novelKey
        let inLibrary = entry?.inLibrary == true
        let downloadedCount = downloads.count(novelKey: key)
        let indices: [Int] = newestFirst ? Array(chapters.indices.reversed()) : Array(chapters.indices)
        SeriesDetailView(
            title: novel.name,
            author: detail?.author,
            meta: [detail?.statusText, sourceName.isEmpty ? nil : sourceName].compactMap { $0 }.joined(separator: " · "),
            about: about,
            chapters: indices.map { index in
                let chapter = chapters[index]
                return SeriesChapterItem(
                    id: chapter.path,
                    title: chapter.name,
                    subtitle: chapter.releaseTime,
                    read: state(index, current: current),
                    progress: index == current ? progress : nil,
                    download: downloadState(chapter, index: index, key: key),
                    open: { reading = NovelPluginReading(location: NovelLocation(chapter: index, progression: 0)) }
                )
            },
            heading: SeriesDetailCopy.heading(count: chapters.count) + (loadingPages && !showingCached ? " · loading more" : ""),
            showsChapters: !chapters.isEmpty,
            sort: SeriesSortControl(newestFirst: newestFirst) { newestFirst = $0 },
            resume: resume(resumeLocation, entry: entry),
            library: SeriesLibraryControl(
                inLibrary: inLibrary,
                hint: SeriesDetailCopy.libraryHint(inLibrary: inLibrary),
                haptics: true,
                action: addToLibrary,
                longPress: addToLibrary,
                remove: { entry?.removeFromLibrary(modelContext) }
            ),
            // Linked by the novel's name, which finished chapters are sent under; the search looks for light novels.
            tracking: SeriesTrackingControl(linked: trackers.isLinked(series: novel.name)) { showingTracking = true },
            // While the list loads the button stays, with nothing to pick, so the row does not jump when it arrives.
            download: chapters.isEmpty
                ? (failure == nil ? SeriesDownloadControl(rows: [:], download: { _ in }, showsQueue: false) : nil)
                : downloadControl(current: current, key: key),
            more: SeriesMoreMenu(
                openInWebView: { Task { if let url = await NovelPluginRuntime.shared.webURL(route.pluginID, path: route.novel.path, isNovel: true) { openURL(url) } } },
                categories: SeriesCategoriesTarget(seriesName: novel.name, saved: inLibrary ? entry : nil),
                removeDownloads: downloadedCount > 0 ? SeriesConfirmation(
                    title: "Remove downloaded chapters?",
                    message: "\(downloadedCount) chapters of “\(novel.name)” will be deleted from this device.",
                    button: "Remove downloads"
                ) { downloads.removeAll(novelKey: key) } : nil
            ),
            isLoading: chapters.isEmpty && failure == nil && (detail == nil || loadingPages),
            isEmpty: detail != nil && chapters.isEmpty && !loadingPages,
            cover: AnyView(NovelPluginCover(pluginID: route.pluginID, url: novel.cover, fills: true)),
            banner: AnyView(failureBanner),
            zoom: zoom,
            autoResume: route.resumes && (!loadingPages || showingCached) && lastReadIsLoaded(entry: entry, location: resumeLocation),
            genreSearch: { genre in sourceSearch(genre) },
            refresh: { await load(force: true) }
        )
        .navigationTitle(novel.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingTracking) { TrackingSheet(series: novel.name, novel: true) }
        .externalLibraryDialogs(library)
        .onAppear { downloads.load(novelKey: novelKey) }
        .fullScreenCover(item: $reading) { start in
            // No zoom transition: on iOS 18 it closes the cover on a sideways swipe, which page turns would set off.
            NovelBookReader { book(start: start.location) }
        }
        .task { await load() }
    }

    private var about: SeriesAboutInfo {
        let parsed = SeriesDescription.parse(detail?.summary ?? "", title: novel.name)
        return SeriesAboutInfo(
            title: novel.name, author: detail?.author, artist: detail?.artist, status: detail?.statusText,
            sourceName: sourceName.isEmpty ? nil : sourceName, genres: detail?.genreList ?? [],
            summary: parsed.summary, alternativeTitles: parsed.alternativeTitles, stats: parsed.stats
        )
    }

    /// The plugin's own screen, searching for a genre held on the page.
    private func sourceSearch(_ genre: String) -> AnyView {
        AnyView(NovelPluginSourceView(route: NovelPluginSourceRoute(
            pluginID: route.pluginID, name: sourceName.isEmpty ? "Novel source" : sourceName, query: genre
        )))
    }

    private func progressText(_ location: NovelLocation?) -> String? {
        guard let location, location.progression > 0 else { return nil }
        return "\(Int((location.progression * 100).rounded()))%"
    }

    /// Chapters before the saved one count as read, the saved one as in progress, the rest as unread.
    private func state(_ index: Int, current: Int?) -> SeriesReadState {
        guard let current else { return .unread }
        if index < current { return .read }
        return index == current ? .inProgress : .unread
    }

    private func resume(_ resumeLocation: NovelLocation?, entry: SavedSeries?) -> SeriesResumeControl? {
        guard !chapters.isEmpty else {
            // The chapter list is still coming: Continue is drawn where it will be, busy, from the saved place.
            guard failure == nil else { return nil }
            let started = entry?.lastReadAt != nil
            let label = SeriesContinueLabel.text(verb: started ? .resume : .start, chapterTitle: entry?.lastChapterTitle)
            return SeriesResumeControl(title: label, accessibilityLabel: "\(label) \(novel.name)", identifier: "read-button", busy: true) {}
        }
        if let location = resumeLocation, chapters.indices.contains(location.chapter) {
            let label = SeriesContinueLabel.text(verb: .resume, chapterTitle: chapters[location.chapter].name)
            return SeriesResumeControl(title: label, accessibilityLabel: "\(label) \(novel.name)", identifier: "read-button") {
                reading = NovelPluginReading(location: location)
            }
        }
        let label = SeriesContinueLabel.text(verb: .start, chapterTitle: chapters[0].name)
        return SeriesResumeControl(title: label, accessibilityLabel: "\(label) \(novel.name)", identifier: "read-button") {
            reading = NovelPluginReading(location: .start)
        }
    }

    @ViewBuilder private var failureBanner: some View {
        if let failure {
            Label(failure, systemImage: "exclamationmark.triangle")
                .foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.margin)
                .padding(.top, 12)
        }
    }

    // MARK: Downloads

    private func downloadState(_ chapter: NovelPluginChapter, index: Int, key: String) -> SeriesChapterDownload {
        switch downloads.status(novelKey: key, chapterPath: chapter.path) {
        case .notDownloaded:
            return .ready { download([chapter], key: key) }
        case .inProgress:
            return .busy
        case .downloaded:
            return .done(open: { reading = NovelPluginReading(location: NovelLocation(chapter: index, progression: 0)) })
        }
    }

    /// Queues `picked`, keeping the chapter list beside them so the novel opens offline.
    /// A novel not in the Library is saved there first: downloading a chapter keeps its novel.
    private func download(_ picked: [NovelPluginChapter], key: String) {
        guard !picked.isEmpty else { return }
        if entry?.inLibrary != true {
            library.addNovelForDownload(novel, pluginID: route.pluginID, chapterCount: chapters.count, context: modelContext) {
                Task.detached(priority: .utility) { NovelChapterStore.keepForLibrary(novelKey: key) }
            }
        }
        downloads.add(picked, pluginID: route.pluginID, novelKey: key)
        // While later pages of the list are still coming, `finishLoading` saves it whole instead.
        if !loadingPages, var saved = detail {
            saved.chapters = chapters
            Task.detached(priority: .utility) {
                // The list on screen may be a saved one up to 12 hours old: the copy keeps that date, so queueing a
                // download doesn't count as asking the source. With no date known, it counts as due for a refresh.
                let fetchedAt = NovelChapterStore.newestFetch(novelKey: key) ?? .distantPast
                NovelChapterStore.saveDetail(saved, novelKey: key, fetchedAt: fetchedAt)
            }
        }
    }

    /// Next 1, 5 and 10, All unread and All, in reading order. Read means before the chapter Continue opens.
    /// Only the rows are worked out on a redraw, in one pass; the chapters themselves are picked when a scope is chosen.
    /// No Download queue row: that page lists comic downloads, not these.
    private func downloadControl(current: Int?, key: String) -> SeriesDownloadControl {
        let start = current ?? 0
        var tally = SeriesDownloadTally()
        for (index, chapter) in chapters.enumerated() {
            // The chapter in progress is not read, so it counts as unread like the ones after it.
            tally.add(
                read: state(index, current: current),
                status: downloads.status(novelKey: key, chapterPath: chapter.path),
                ahead: index >= start
            )
        }
        return SeriesDownloadControl(rows: tally.rows, download: { scope in
            let candidates = chapters.enumerated().map { index, chapter in
                SeriesDownloadCandidate(
                    id: chapter.path, read: state(index, current: current),
                    downloaded: downloads.status(novelKey: key, chapterPath: chapter.path) != .notDownloaded
                )
            }
            let ids = Set(SeriesDownloadPick.ids(scope, in: candidates))
            download(chapters.filter { ids.contains($0.path) }, key: key)
        }, showsQueue: false)
    }

    /// Asks for a category first when the Library has any, as a manga series page does. Removing goes through
    /// `SeriesLibraryControl.remove` and never reaches here.
    private func addToLibrary() {
        guard entry?.inLibrary != true else { return }
        let key = novelKey
        library.addNovel(novel, pluginID: route.pluginID, chapterCount: chapters.count, context: modelContext) {
            Task.detached(priority: .utility) { NovelChapterStore.keepForLibrary(novelKey: key) }
        }
    }

    private func book(start: NovelLocation) -> NovelBook {
        let chapters = chapters
        let pluginID = route.pluginID
        let novel = novel
        let context = modelContext
        let trackers = trackers
        let names = chapters.map(\.name)
        let log = FinishLog()
        // A finished chapter goes to the trackers the novel is linked to, by the number in its name.
        let track: @MainActor (NovelLocation) -> Void = { location in
            guard let done = log.finishes.finished(at: location), names.indices.contains(done) else { return }
            Task { await trackers.recordFinished(title: names[done], series: novel.name) }
        }
        return NovelBook(
            title: novel.name,
            chapters: chapters.enumerated().map { NovelChapter(path: PluginNovelContent.path(forChapter: $0.offset), title: $0.element.name) },
            content: PluginNovelContent(pluginID: pluginID, novelPath: novel.path, chapters: chapters),
            start: start,
            record: { [cache = EntryCache(entry)] location in
                // Progress arrives as the reader scrolls; the entry is looked up once, not on every event.
                guard Privacy.recordsProgress else { return }
                let saved = cache.entry ?? SavedSeries.novelPluginEntry(context, pluginID: pluginID, novel: novel)
                cache.entry = saved
                saved.recordNovelPlugin(chapters: chapters, location: location)
                track(location)
            },
            finished: { track(NovelLocation(chapter: names.count - 1, progression: 1)) },
            save: { try? context.save() }
        )
    }

    /// The novel's page, then the rest of its chapter list one page at a time, for sources that split it. A saved page
    /// younger than `CacheFreshness.maxAge` is shown as it is, without starting the plugin; a pull (`force`) asks anyway.
    private func load(force: Bool = false) async {
        let runtime = NovelPluginRuntime.shared
        let key = novelKey
        let pluginID = route.pluginID
        // The page as last seen shows at once.
        let kept = await Task.detached(priority: .userInitiated, operation: {
            NovelChapterStore.readSavedDetail(novelKey: key)
        }).value
        if detail == nil, let kept, detail == nil, !kept.detail.chapters.isEmpty {
            detail = kept.detail
            chapters = kept.detail.chapters
            showingCached = true
        }
        if sourceName.isEmpty, let saved = await Task.detached(priority: .userInitiated, operation: {
            NovelPlugins.savedDescriptor(pluginID)
        }).value {
            sourceName = saved.name
        }
        // A recent saved list is the list: no hidden web view, and no chapter pages asked for.
        guard force || chapters.isEmpty || CacheFreshness.needsRefresh(fetchedAt: kept?.fetchedAt) else {
            showingCached = false
            failure = nil
            return
        }
        // While a cached list is up, a paged source's first page would replace thousands of chapters with a few
        // dozen; the cached list stays until the fresh one is complete.
        let keepShown = !chapters.isEmpty
        do {
            let descriptor = try await runtime.descriptor(route.pluginID)
            sourceName = descriptor.name
            let fresh = try await runtime.novel(route.pluginID, path: route.novel.path)
            let paged = descriptor.hasParsePage && fresh.chapterPages > 1
            detail = fresh
            if !(paged && keepShown) { chapters = fresh.chapters }
            failure = nil
            if let entry {
                entry.title = fresh.name.isEmpty ? entry.title : fresh.name
                if let cover = fresh.cover { entry.thumbnailURL = cover }
            }
            guard paged else { return finishLoading() }
            loadingPages = true
            defer { loadingPages = false }
            var all = fresh.chapters
            var known = Set(all.map(\.path))
            // Each publish redraws the page over the whole list, so pages are shown in batches, not one by one.
            var published = ContinuousClock.now
            // Page 1 is usually what parseNovel already returned; ask for it only when it gave no chapters.
            for page in (fresh.chapters.isEmpty ? 1 : 2)...fresh.chapterPages {
                let more: NovelPluginPage
                do {
                    more = try await runtime.chapterPage(route.pluginID, path: route.novel.path, page: page)
                } catch {
                    if !keepShown { chapters = all }
                    throw error
                }
                for chapter in more.chapters where known.insert(chapter.path).inserted { all.append(chapter) }
                if !keepShown, ContinuousClock.now - published > .milliseconds(500) {
                    chapters = all
                    published = .now
                }
            }
            chapters = all
            finishLoading()
        } catch {
            failure = error.localizedDescription
        }
    }

    /// Runs once the whole chapter list is in, so the copy kept with the downloads is never cut to the first page.
    private func finishLoading() {
        showingCached = false
        if var saved = detail {
            saved.chapters = chapters
            let key = novelKey
            let keepWithDownloads = downloads.hasAny(novelKey: key)
            let inLibrary = entry?.inLibrary == true
            Task.detached(priority: .utility) {
                NovelChapterStore.saveFetchedDetail(saved, novelKey: key, inLibrary: inLibrary, withDownloads: keepWithDownloads)
            }
        }
        if let entry, entry.inLibrary, !chapters.isEmpty {
            let counted = entry.chapterCount != chapters.count
            if counted { entry.chapterCount = chapters.count }
            // The page shows the chapters, so none of them is new on the Library card any more.
            if entry.markChaptersSeen() || counted { try? modelContext.save() }
        }
    }
}
