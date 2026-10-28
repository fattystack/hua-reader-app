import ReaderCore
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
    @State private var generation = 0

    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(items) { series in
                    NavigationLink(value: ExternalSeriesRoute(pkg: route.pkg, source: selected, series: series)) {
                        VStack(alignment: .leading, spacing: 6) {
                            ExternalCover(pkg: route.pkg, source: selected, url: series.thumbnail_url)
                            Text(series.title).font(.footnote).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.plain)
                    .onAppear { if series == items.last, hasNext, !loading { Task { await load(reset: false) } } }
                }
            }
            .padding(.horizontal, 16)
            if loading { ProgressView().frame(maxWidth: .infinity).padding() }
        }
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
            if sources.count > 1 {
                ToolbarItem(placement: .primaryAction) {
                    Picker("Source", selection: $selected) {
                        ForEach(sources) { Text("\($0.name) (\($0.lang))").tag($0.index) }
                    }
                    .pickerStyle(.menu)
                }
            }
        }
        .onChange(of: selected) { Task { await load(reset: true) } }
        .task {
            let adapter = await ExternalSources.adapter(route.pkg)
            sources = (try? await adapter.sources()) ?? []
            await load(reset: true)
        }
    }

    @ViewBuilder
    private var status: some View {
        if let failure {
            ContentUnavailableView {
                Label("Couldn’t Load", systemImage: "exclamationmark.triangle")
            } description: {
                Text(failure.message)
            } actions: {
                Button("Try Again") { Task { await load(reset: true) } }.buttonStyle(.borderedProminent)
                ExternalErrorDetailsButton(error: failure)
            }
        } else if !loading && items.isEmpty && generation > 0 {
            if term.isEmpty { ContentUnavailableView("Nothing Here", systemImage: "books.vertical") } else { ContentUnavailableView.search(text: term) }
        }
    }

    private var title: String {
        sources.count > 1 ? sources[min(selected, sources.count - 1)].name : route.name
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
            let result = term.isEmpty
                ? try await adapter.popular(source: selected, page: page)
                : try await adapter.search(source: selected, page: page, query: term)
            guard mine == generation else { return } // a newer request owns the screen
            let known = Set(items.map(\.id))
            items += result.mangas.filter { !known.contains($0.id) }
            hasNext = result.has_next
            page += 1
        } catch {
            guard mine == generation else { return }
            failure = .of(error)
        }
    }
}

/// The smallest series screen: details and the chapter names. Opening a chapter in the reader comes in a later phase.
struct ExternalSeriesView: View {
    let route: ExternalSeriesRoute
    @State private var series: ExternalSeries
    @State private var chapters: [ExternalChapter] = []
    @State private var failure: ExternalSourceError?

    init(route: ExternalSeriesRoute) {
        self.route = route
        _series = State(initialValue: route.series)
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
                if let failure {
                    HStack {
                        Label(failure.message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                        ExternalErrorDetailsButton(error: failure)
                    }
                }
                if !series.description.isEmpty { Text(series.description) }
                if !chapters.isEmpty {
                    Text("\(chapters.count) Chapters").font(.headline)
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(chapters, id: \.url) { Text($0.name) }
                    }
                }
            }
            .padding()
        }
        .navigationTitle(series.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        let adapter = await ExternalSources.adapter(route.pkg)
        do {
            // The saved chapters go along; the adapter makes a repeat request wait for the one already running.
            let result = try await adapter.update(source: route.source, series: route.series, chapters: chapters)
            series = result.manga
            chapters = result.chapters
            failure = nil
        } catch { failure = .of(error) }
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
    var items: [ExternalSeries] = []
    var error: String?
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
            group.source = try await adapter.sources().first?.index ?? 0
            group.items = try await adapter.search(source: group.source, page: 1, query: term).mangas
        } catch { group.error = error.localizedDescription }
        return group
    }
}
