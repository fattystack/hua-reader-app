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
                errorMessage = error.localizedDescription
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
            last = true
            errorMessage = error.localizedDescription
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
    @State private var openComic: UUID?
    @Environment(DownloadQueue.self) private var downloads
    @Environment(ImportController.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @Query private var comics: [ComicRecord]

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
        .modifier(ReaderCover(comicID: $openComic))
        .task(id: reload) { await load() }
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
                }
            )
        }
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
                Text(route.series.title).font(.title2.bold())
                Text(route.server.title).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func load() async {
        do {
            var all: [KomgaBook] = []
            var page = 0
            while true {
                let result: KomgaPage<KomgaBook> = try await komgaGet(route.server.api.books(series: route.series.id, page: page), source: route.server.source)
                all += result.content
                if result.last || result.content.isEmpty { break }
                page += 1
            }
            books = all
        } catch {
            errorMessage = error.localizedDescription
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

/// Streams the pages of a server book into the caches folder, opens at `start` and reports page turns through `save`.
struct RemoteReaderView: View {
    /// Folder below the caches directory; nil when the server sent an id that is not safe to use in a path.
    let cache: String?
    let count: Int
    let start: Int
    let source: ServerSource
    /// URL of a 0-based page.
    let pageURL: (Int) -> URL?
    let save: (Int) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @State private var urls: [URL] = []
    @State private var page = 0
    @State private var sent = -1
    @State private var syncTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var downloadError: String?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black.ignoresSafeArea()
                if urls.isEmpty {
                    ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel("Opening book")
                } else {
                    PagedReader(
                        urls: urls, rtl: false, perSlot: 1,
                        maxPixel: min(8192, max(geo.size.width, geo.size.height) * displayScale * 4),
                        background: .black, page: $page, onCenterTap: {}
                    )
                    .ignoresSafeArea()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Page \(page + 1) of \(urls.count)")
                }
                if let downloadError {
                    VStack(spacing: 8) {
                        Text(downloadError).font(.subheadline).multilineTextAlignment(.center)
                        Button("Retry") { self.downloadError = nil; Task { await open() } }.buttonStyle(.borderedProminent)
                    }
                    .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                Button { close() } label: {
                    Image(systemName: "xmark").font(.body.weight(.semibold)).padding(12)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .foregroundStyle(.white)
                .accessibilityLabel("Close")
                .padding()
            }
        }
        .statusBarHidden()
        .task { await open() }
        .onChange(of: page) { _, _ in scheduleSync() }
        .komgaAlert($errorMessage, onDismiss: { dismiss() })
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
            for step in 0..<count {
                let index = (first + step) % count
                if !FileManager.default.fileExists(atPath: files[index].path) {
                    guard let url = pageURL(index) else { throw ServerError.network("Invalid page link.") }
                    let data = try await ServerClient.data(url, source: source)
                    try data.write(to: files[index], options: .atomic)
                }
                if step == min(2, count - 1) {
                    page = first
                    sent = first
                    urls = files
                }
            }
        } catch {
            if urls.isEmpty { errorMessage = error.localizedDescription } else { downloadError = "Couldn't download more pages. \(error.localizedDescription)" }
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
    func komgaAlert(_ message: Binding<String?>, onDismiss: @escaping () -> Void = {}) -> some View {
        alert(
            "Couldn't load from server",
            isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })
        ) {
            Button("OK") { message.wrappedValue = nil; onDismiss() }
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
