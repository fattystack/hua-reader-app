import ReaderCore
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

private struct KomgaBooksRoute: Hashable {
    var server: KomgaServer
    var series: KomgaSeries
}

extension View {
    func komgaDestinations() -> some View {
        navigationDestination(for: KomgaServer.self) { KomgaLibrariesView(server: $0) }
            .navigationDestination(for: KomgaSeriesRoute.self) { route in
                KomgaList(
                    title: route.library.name, source: route.server.source,
                    url: { route.server.api.series(library: route.library.id, page: $0) }
                ) { (series: KomgaSeries) in
                    NavigationLink(value: KomgaBooksRoute(server: route.server, series: series)) {
                        KomgaRow(
                            thumbnail: route.server.api.seriesThumbnail(series.id), source: route.server.source,
                            title: series.title, subtitle: "\(series.booksCount) \(series.booksCount == 1 ? "book" : "books")"
                        )
                    }
                }
            }
            .navigationDestination(for: KomgaBooksRoute.self) { KomgaBooksView(route: $0) }
    }
}

private func komgaGet<T: Decodable>(_ url: URL?, source: ServerSource) async throws -> T {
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
    @State private var reading: KomgaBook?
    @State private var reload = 0

    var body: some View {
        let server = route.server
        KomgaList(
            title: route.series.title, source: server.source, reload: reload,
            url: { server.api.books(series: route.series.id, page: $0) }
        ) { (book: KomgaBook) in
            Button { reading = book } label: {
                KomgaRow(
                    thumbnail: server.api.bookThumbnail(book.id), source: server.source,
                    title: book.title, subtitle: book.statusText, done: book.readProgress?.completed == true
                )
            }
            .foregroundStyle(.primary)
        }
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
