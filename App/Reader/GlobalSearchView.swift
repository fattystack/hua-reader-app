import ReaderCore
import SwiftData
import SwiftUI

/// What holding a title on a series page opens: that title searched in every source Browse's search covers (the servers,
/// and the installed extensions in the languages Browse shows), on a page pushed over the series. The field at the top
/// edits the search. Results open on the same stack, whichever tab the series page is on.
struct GlobalSearchView: View {
    @Query(sort: \ServerRecord.createdAt) private var servers: [ServerRecord]
    @Query(sort: \InstalledExtensionRecord.name) private var installed: [InstalledExtensionRecord]
    @AppStorage(Privacy.downloadedOnlyKey) private var downloadedOnly = false
    @State private var text: String
    /// The term the results on screen are for; empty until the first search.
    @State private var searched = ""
    @State private var serverResults: [SearchGroup<BrowseHit>] = []
    @State private var externalResults: [ExternalSearchGroup] = []
    @State private var searching = false
    /// Each searched server's catalog, which its result section's header opens.
    @State private var serverRoutes: [UUID: BrowseRoute] = [:]
    @State private var opened: SourceSearchTarget?
    @State private var browser: BrowserRequest?
    @State private var library = ExternalLibraryController()

    init(term: String) {
        _text = State(initialValue: term)
    }

    /// Installed packages in a language Browse's globe leaves on: the set Browse's own search uses.
    private var packages: [ExternalPackage] {
        guard !downloadedOnly else { return [] }
        let hidden = BrowseLanguages.load()
        return installed.filter { $0.hasFile && !hidden.contains($0.lang) }.map(ExternalPackage.init)
    }

    private var sources: [BrowseSource] { downloadedOnly ? [] : servers.compactMap(BrowseSource.init) }

    var body: some View {
        ScrollView {
            // Lazy, as in Browse: a search can return hundreds of results, and each row loads its cover once it is built.
            LazyVStack(alignment: .leading, spacing: 0) {
                SourceSearchSections(
                    term: searched, servers: serverResults, extensions: externalResults, serverRoutes: serverRoutes,
                    library: library
                ) { target in
                    opened = target
                } retry: {
                    Task { await search() }
                } browse: {
                    browser = $0
                }
            }
            .padding(.bottom, Theme.sectionGap)
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay { status }
        .themedPage()
        .navigationTitle("Global search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search all sources")
        .onSubmit(of: .search) { Task { await search() } }
        .navigationDestination(item: $opened) { target in
            switch target {
            case .server(let route): route.page
            case .external(let route): ExternalSeriesView(route: route)
            case .source(let route): ExternalSourceView(route: route)
            }
        }
        .inAppBrowser($browser) { Task { await search() } }
        .externalLibraryDialogs(library)
        .task {
            // Once: coming back from a result keeps what was found.
            guard searched.isEmpty else { return }
            await search()
        }
    }

    @ViewBuilder private var status: some View {
        if packages.isEmpty, sources.isEmpty {
            ContentUnavailableView(
                "No sources to search", systemImage: "magnifyingglass",
                description: Text(downloadedOnly
                    ? "Downloaded only is on, so no source is searched."
                    : "Install an extension or add a server in Browse.")
            )
        } else if searching, serverResults.isEmpty, externalResults.isEmpty {
            ProgressView()
        } else if !searching, !searched.isEmpty, serverResults.isEmpty, externalResults.isEmpty {
            ContentUnavailableView.search(text: searched)
        }
    }

    /// Servers and each package show up as they answer. A newer search wins over a slow answer to an older one.
    private func search() async {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        searched = term
        searching = true
        serverResults = []
        externalResults = []
        // Read here, on the main actor: the search itself runs off it.
        let sources = self.sources
        let packages = self.packages
        serverRoutes = Dictionary(sources.compactMap { source in source.route.map { (source.id, $0) } }, uniquingKeysWith: { first, _ in first })
        async let external: Void = ExternalBrowseSearch.run(term, in: packages) { groups in
            if term == searched { externalResults = groups }
        }
        let found = await BrowseSearch.run(term, in: sources)
        if term == searched { serverResults = found }
        await external
        if term == searched { searching = false }
    }
}

extension BrowseRoute {
    /// The page this route opens, for a page that pushes it itself rather than through its NavigationStack's path.
    @MainActor @ViewBuilder var page: some View {
        switch self {
        case .opds(let location): OPDSFeedView(location: location)
        case .book(let book): OPDSBookView(book: book)
        case .komga(let server): KomgaLibrariesView(server: server)
        case .komgaLatest(let server): KomgaLatestView(server: server)
        case .komgaSeries(let route): KomgaBooksView(route: route)
        }
    }
}
