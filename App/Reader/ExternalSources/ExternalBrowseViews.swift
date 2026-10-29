import ReaderCore
import SwiftData
import SwiftUI

struct ExternalSourceRoute: Hashable {
    let pkg: String
    let name: String
    var icon: URL?
}

struct ExternalSeriesRoute: Hashable {
    let pkg: String
    let source: Int
    let series: ExternalSeries
    /// The source's site, so the series page can open it without asking the engine again.
    var baseURL: String = ""
}

extension ExternalSources {
    static func adapter(_ pkg: String) async -> any ExternalSourceAdapter { await ExternalSourceRegistry.shared.adapter(for: pkg) }
}

/// Browse's "External" rows: one per installed package.
struct ExternalSourceRow: View {
    let package: ExternalPackage

    var body: some View {
        NavigationLink(value: ExternalSourceRoute(pkg: package.pkg, name: package.name, icon: package.icon)) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(package.name)
                    Text([package.lang, package.sourceCount > 1 ? ExternalSources.count(package.sourceCount, "source") : nil]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } icon: {
                SourceIcon(url: package.icon, file: package.iconFile, name: package.name)
            }
        }
        .accessibilityIdentifier("external-source-\(package.pkg)")
    }
}

/// A package's icon: the copy saved at install, else its repository's link (http/https, 2 MB cap); its first letter while loading or on failure.
struct SourceIcon: View {
    let url: URL?
    var file: URL?
    let name: String
    private static let maxBytes = 2 << 20
    private static let cache = NSCache<NSURL, UIImage>()
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Text(String(name.prefix(1)).uppercased())
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.indigo)
            }
        }
        .frame(width: 30, height: 30)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityHidden(true)
        .task(id: [file, url]) {
            if let file, let local = UIImage(contentsOfFile: file.path) { image = local; return }
            guard let url, ["http", "https"].contains(url.scheme?.lowercased()) else { return }
            if let cached = Self.cache.object(forKey: url as NSURL) { image = cached; return }
            guard let loaded = await Self.fetch(url) else { return }
            Self.cache.setObject(loaded, forKey: url as NSURL)
            image = loaded
        }
    }

    private static func fetch(_ url: URL) async -> UIImage? {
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
        return UIImage(data: body)
    }
}

/// A cover loaded through the source (it may need that source's own headers).
struct ExternalCover: View {
    let pkg: String
    let source: Int
    let url: String
    @State private var image: UIImage?

    var body: some View {
        Rectangle().fill(.quaternary)
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .task {
                guard !url.isEmpty else { return }
                let adapter = await ExternalSources.adapter(pkg)
                // shortcut: the cover goes through the page-image call with no page URL and is not cached; add a cache when grids get long.
                guard let data = try? await adapter.image(source: source, page: ExternalPage(index: 0, name: "", url: "", image_url: url)) else { return }
                image = UIImage(data: data)
            }
            .accessibilityHidden(true)
    }
}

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
    @State private var feed = Feed.popular
    @State private var generation = 0
    @State private var browser: BrowserRequest?
    private enum Feed: String, CaseIterable, Hashable { case popular = "Popular", latest = "Latest" }
    @State private var library = ExternalLibraryController()
    @Query(filter: #Predicate<SavedSeries> { $0.inLibrary && $0.externalPkg != nil }) private var savedSeries: [SavedSeries]

    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 12, alignment: .top)]

    var body: some View {
        let saved = savedSeries.externalByKey
        ScrollView {
            LazyVGrid(columns: columns, spacing: 16) {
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
                    .buttonStyle(.plain)
                    .externalLibraryActions(library, pkg: route.pkg, source: selected, series: series, saved: entry)
                    .onAppear { if series == items.last, hasNext, !loading { Task { await load(reset: false) } } }
                }
            }
            .padding(.horizontal, 16)
            if loading { ProgressView().frame(maxWidth: .infinity).padding() }
        }
        .externalLibraryDialogs(library)
        .overlay { status }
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
        .onSubmit(of: .search) {
            term = text.trimmingCharacters(in: .whitespaces)
            Task { await load(reset: true) }
        }
        .onChange(of: text) { _, new in
            if new.isEmpty, !term.isEmpty { term = ""; Task { await load(reset: true) } }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let url = sourceBaseURL {
                    Button { browser = BrowserRequest(url: url, packageID: route.pkg) } label: { Image(systemName: "globe") }
                        .accessibilityLabel("Open in Browser")
                }
                Picker("List", selection: $feed) {
                    ForEach(Feed.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("external-feed")
                if sources.count > 1 {
                    Picker("Source", selection: $selected) {
                        ForEach(sources) { Text("\($0.name) (\($0.lang))").tag($0.index) }
                    }
                    .pickerStyle(.menu)
                }
            }
        }
        .inAppBrowser($browser) { Task { await load(reset: true) } }
        .onChange(of: selected) { Task { await load(reset: true) } }
        .onChange(of: feed) { _, _ in Task { await load(reset: true) } }
        .task {
            let adapter = await ExternalSources.adapter(route.pkg)
            sources = (try? await adapter.sources()) ?? []
            await load(reset: true)
        }
    }

    @ViewBuilder
    private var status: some View {
        if let failure {
            SourceLoadFailure(error: failure, prominent: true, blockingURL: sourceBaseURL) {
                Task { await load(reset: true) }
            } browse: { browser = BrowserRequest(url: $0, packageID: route.pkg) }
        } else if !loading && items.isEmpty && generation > 0 {
            if term.isEmpty { ContentUnavailableView("Nothing Here", systemImage: "books.vertical") } else { ContentUnavailableView.search(text: term) }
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
            if !term.isEmpty {
                result = try await adapter.search(source: selected, page: page, query: term)
            } else if feed == .latest {
                result = try await adapter.latest(source: selected, page: page)
            } else {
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

/// A chapter with its pages, ready for the reader.
private struct ExternalReading: Identifiable {
    let chapter: ExternalChapter
    let pages: [ExternalPage]
    var id: String { chapter.url }
}

/// Series details and chapters: tap one to stream it from the source, or download it into the library.
// shortcut: reading leaves no History or progress yet; a series has no library identity until it gets one (F19 3b).
struct ExternalSeriesView: View {
    let route: ExternalSeriesRoute
    @State private var series: ExternalSeries
    @State private var chapters: [ExternalChapter] = []
    @State private var failure: ExternalSourceError?
    @State private var oldestFirst = false
    @State private var opening: ExternalChapter?
    @State private var reading: ExternalReading?
    @State private var openComic: UUID?
    @Environment(DownloadQueue.self) private var downloads
    @Environment(ImportController.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @Query private var comics: [ComicRecord]
    @Query private var extensions: [InstalledExtensionRecord]
    @Query(filter: #Predicate<SavedSeries> { $0.externalPkg != nil }) private var savedExternal: [SavedSeries]
    @State private var library = ExternalLibraryController()
    @State private var browser: BrowserRequest?
    @State private var resolvedBase = ""
    @State private var failedChapter: ExternalChapter?
    @State private var confirmingRemove = false
    @State private var libraryTaps = 0
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true

    init(route: ExternalSeriesRoute) {
        self.route = route
        _series = State(initialValue: route.series)
    }

    /// Library comics of this series, by title: how a chapter is matched to what the queue imported.
    private var seriesComics: [String: ComicRecord] {
        Dictionary(comics.filter { $0.seriesName == series.title }.map { ($0.title, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private var about: SeriesAboutInfo {
        let parsed = SeriesDescription.parse(series.description, title: series.title)
        let package = extensions.first { $0.pkg == route.pkg }
        let status = [1: "Ongoing", 2: "Completed", 3: "Licensed", 4: "Publishing Finished", 5: "Cancelled", 6: "On Hiatus"][series.status]
        return SeriesAboutInfo(
            title: series.title, author: series.author.isEmpty ? nil : series.author, artist: series.artist.isEmpty ? nil : series.artist,
            status: status, sourceName: package?.name, sourceLanguage: package?.lang.lowercased(),
            genres: series.genre.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
            summary: parsed.summary, alternativeTitles: parsed.alternativeTitles, stats: parsed.stats,
            cover: AnyView(ExternalCover(pkg: route.pkg, source: route.source, url: series.thumbnail_url)))
    }

    private var missing: [ExternalChapter] { chapters.filter { status(of: $0, library: seriesComics) == .notDownloaded } }

    private var sourceBase: String { route.baseURL.isEmpty ? resolvedBase : route.baseURL }

    /// The series page, or the source's site when the series link is only a path.
    private var seriesBrowserURL: URL? { SourceLinks.page(base: sourceBase, path: series.url) }

    /// The Library entry while the series is in the Library.
    private var saved: SavedSeries? {
        let key = SavedSeries.externalKey(pkg: route.pkg, source: route.source, url: route.series.url)
        return savedExternal.first { $0.inLibrary && $0.externalKey == key }
    }

    private var libraryButton: some View {
        let inLibrary = saved != nil
        return Button {
            libraryTaps += 1
            if inLibrary { confirmingRemove = true } else {
                library.add(series, pkg: route.pkg, source: route.source, chapterCount: chapters.count, context: modelContext)
            }
        } label: {
            Label(inLibrary ? "In Library" : "Add to Library", systemImage: inLibrary ? "heart.fill" : "heart")
                .frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .tint(inLibrary ? Color.accentColor : .secondary)
        .accessibilityLabel(inLibrary ? "In Library" : "Add to Library")
        .accessibilityHint(inLibrary ? "Removes the series from your Library" : "Saves the series without downloading it")
        .sensoryFeedback(.impact(weight: .light), trigger: libraryTaps) { _, _ in hapticsEnabled }
        .confirmationDialog("Remove from Library?", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Remove from Library", role: .destructive) {
                if let saved { library.remove(saved, context: modelContext) }
            }
        } message: {
            Text("“\(series.title)” will no longer be in your Library. Downloaded chapters stay on this device.")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 16) {
                    ExternalCover(pkg: route.pkg, source: route.source, url: series.thumbnail_url).frame(width: 110)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(series.title).font(.title3.bold())
                        if !series.author.isEmpty { Text(series.author).foregroundStyle(.secondary) }
                    }
                }
                libraryButton
                if let failure {
                    if failure.checkURL != nil {
                        SourceLoadFailure(error: failure, prominent: false) {
                            if let chapter = failedChapter { open(chapter) } else { Task { await load() } }
                        } browse: { browser = BrowserRequest(url: $0, packageID: route.pkg) }
                    } else {
                        HStack {
                            Label(failure.message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                            ExternalErrorDetailsButton(error: failure)
                        }
                    }
                }
                SeriesAboutSection(info: about).padding(.horizontal, -16)
                if !chapters.isEmpty { chapterList }
            }
            .padding()
        }
        .navigationTitle(series.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if let url = seriesBrowserURL {
                        Button("Open in Browser", systemImage: "globe") { browser = BrowserRequest(url: url, packageID: route.pkg) }
                    }
                    Button("Download All Chapters") {
                        downloads.add(missing, series: series.title, pkg: route.pkg, source: route.source, importer: importer, context: modelContext)
                    }
                    .disabled(missing.isEmpty)
                } label: {
                    Image(systemName: "arrow.down.circle")
                }
                .accessibilityLabel("Download options")
            }
        }
        .externalLibraryDialogs(library)
        .modifier(ReaderCover(comicID: $openComic))
        .fullScreenCover(item: $reading) { item in
            RemoteReaderView(
                cache: ExternalChapterDownload.cacheKey(pkg: route.pkg, source: route.source, chapter: item.chapter),
                count: item.pages.count, start: 0,
                fetch: { [pkg = route.pkg, source = route.source, pages = item.pages] index in
                    try await ExternalSources.adapter(pkg).image(source: source, page: pages[index])
                },
                save: { _ in }, errorTitle: "Couldn't load from this source",
                title: item.chapter.name, series: route.series.title,
                modeKey: "external:\(route.pkg):\(route.source):\(route.series.url)"
            )
        }
        .inAppBrowser($browser) {
            let chapter = failedChapter
            Task {
                await load()
                if let chapter { open(chapter) }
            }
        }
        .task { await load() }
        .task {
            guard route.baseURL.isEmpty else { return }
            let infos = (try? await ExternalSources.adapter(route.pkg).sources()) ?? []
            resolvedBase = infos.first { $0.index == route.source }?.baseURL ?? ""
        }
        .refreshable { await load() }
    }

    private var chapterList: some View {
        let shown = oldestFirst ? Array(chapters.reversed()) : chapters
        let library = seriesComics
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("\(chapters.count) \(chapters.count == 1 ? "Chapter" : "Chapters")").font(.headline)
                Spacer()
                Button { oldestFirst.toggle() } label: {
                    Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Sort chapters")
                .accessibilityValue(oldestFirst ? "Oldest first" : "Newest first")
            }
            LazyVStack(spacing: 0) {
                ForEach(shown, id: \.url) { chapter in
                    HStack(spacing: 0) {
                        Button { open(chapter) } label: {
                            ExternalChapterRow(chapter: chapter, opening: opening == chapter)
                        }
                        .buttonStyle(.plain)
                        .disabled(opening != nil)
                        downloadButton(chapter, library: library)
                    }
                    Divider()
                }
            }
        }
    }

    /// Asks the source for the chapter's pages, then shows the reader; the row spins meanwhile.
    private func open(_ chapter: ExternalChapter) {
        guard opening == nil else { return }
        opening = chapter
        Task {
            do {
                let pages = try await ExternalChapterDownload.pages(pkg: route.pkg, source: route.source, chapter: chapter)
                failure = nil
                failedChapter = nil
                reading = ExternalReading(chapter: chapter, pages: pages)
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

    private func status(of chapter: ExternalChapter, library: [String: ComicRecord]) -> ChapterDownloadStatus {
        let item = downloads.item(ExternalChapterDownload.id(pkg: route.pkg, source: route.source, chapter: chapter))
        return DownloadQueueState.status(of: item, stem: DownloadItem.stem(of: chapter.name), library: Set(library.keys))
    }

    @ViewBuilder
    private func downloadButton(_ chapter: ExternalChapter, library: [String: ComicRecord]) -> some View {
        switch status(of: chapter, library: library) {
        case .notDownloaded:
            Button {
                downloads.add([chapter], series: series.title, pkg: route.pkg, source: route.source, importer: importer, context: modelContext)
            } label: {
                Image(systemName: "arrow.down.circle").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Download \(chapter.name)")
        case .inProgress:
            ProgressView().frame(width: 44, height: 44)
                .accessibilityLabel("Downloading \(chapter.name)")
        case .downloaded:
            let comic = library[DownloadItem.stem(of: chapter.name)]
            Button { openComic = comic?.id } label: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).frame(width: 44, height: 44)
            }
            .disabled(comic == nil)
            .accessibilityLabel("Downloaded \(chapter.name)")
            .accessibilityHint("Opens the downloaded copy")
        }
    }

    private func load() async {
        let adapter = await ExternalSources.adapter(route.pkg)
        do {
            // The saved chapters go along; the adapter makes a repeat request wait for the one already running.
            let result = try await adapter.update(source: route.source, series: route.series, chapters: chapters)
            series = result.manga
            chapters = result.chapters
            saved?.refreshExternal(result.manga, chapterCount: result.chapters.count)
            failure = nil
            failedChapter = nil
        } catch {
            if LoadFailure.reason(error) != nil {
                failure = .of(error)
                failedChapter = nil
            }
        }
    }
}

private struct ExternalChapterRow: View {
    let chapter: ExternalChapter
    let opening: Bool

    /// Scanlator and upload date, whichever the source gave.
    private var detail: String {
        let date = chapter.date_upload > 0
            ? Date(timeIntervalSince1970: TimeInterval(chapter.date_upload) / 1000).formatted(date: .abbreviated, time: .omitted) : ""
        return [chapter.scanlator, date].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(chapter.name).font(.body.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if opening { ProgressView() }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A source that failed to load. A bot check offers the browser; every other failure keeps Try Again and Details.
struct SourceLoadFailure: View {
    let error: ExternalSourceError
    var prominent: Bool
    /// Where "Open in Browser" goes for a block the bridge did not mark as a bot check.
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
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Open in Browser") { browse(url) }.buttonStyle(.borderedProminent)
                        Button("Try Again", action: retry)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if prominent {
            ContentUnavailableView {
                Label("Couldn’t Load", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.message).lineLimit(3)
            } actions: {
                Button("Try Again", action: retry).buttonStyle(.borderedProminent)
                if error.message.hasPrefix("This site is blocking"), let url = blockingURL {
                    Button("Open in Browser") { browse(url) }
                }
                ExternalErrorDetailsButton(error: error)
            }
        } else {
            HStack {
                Label(error.message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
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
            for await group in tasks where !group.items.isEmpty || group.error != nil {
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
