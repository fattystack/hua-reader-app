import ReaderCore
import SwiftData
import SwiftUI

struct BrowseView: View {
    @Environment(ImportController.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ServerRecord.createdAt) private var servers: [ServerRecord]
    @Query(sort: \InstalledExtensionRecord.name) private var allInstalled: [InstalledExtensionRecord]
    private var installed: [InstalledExtensionRecord] { allInstalled.filter(\.hasFile) }
    @Environment(ProStore.self) private var pro
    @AppStorage(Privacy.downloadedOnlyKey) private var downloadedOnly = false
    @State private var showAddServer = false
    @State private var showPaywall = false
    @State private var path = NavigationPath()
    @State private var query = ""
    @State private var results: [SearchGroup<BrowseHit>]?
    @State private var externalResults: [ExternalSearchGroup] = []
    @State private var searching = false
    @State private var migrating = false
    @State private var library = ExternalLibraryController()
    @State private var browser: BrowserRequest?
    @Query(filter: #Predicate<SavedSeries> { $0.inLibrary && $0.externalPkg != nil }) private var savedSeries: [SavedSeries]

    var body: some View {
        NavigationStack(path: $path) {
            Group { if migrating && !downloadedOnly { MigrateView(migrating: $migrating) } else { sourcesList } }
            .navigationTitle("Browse")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        Image(systemName: "arrow.down.circle")
                    }
                    .accessibilityLabel("Downloads")
                }
            }
            .navigationDestination(for: OPDSLocation.self) { OPDSFeedView(location: $0) }
            .navigationDestination(for: OPDSBook.self) { OPDSBookView(book: $0) }
            .komgaDestinations()
            .navigationDestination(for: ExternalSourceRoute.self) { ExternalSourceView(route: $0) }
            .navigationDestination(for: ExternalSeriesRoute.self) { ExternalSeriesView(route: $0) }
            #if DEBUG
            .onChange(of: servers.count, initial: true) { // `-UITestDropKavitaKey`: simulate a Keychain that lost the key.
                guard ProcessInfo.processInfo.arguments.contains("-UITestDropKavitaKey") else { return }
                for server in servers where server.kind == .kavita { Keychain.setPassword("", for: server.id) }
            }
            #endif
            .sheet(isPresented: $showAddServer) { AddServerView() }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .inAppBrowser($browser) { Task { await search() } }
            .externalLibraryDialogs(library)
        }
    }

    private var sourcesList: some View {
            List {
                if !downloadedOnly { BrowseModePicker(migrating: $migrating) } // Migrate needs servers.
                if let results {
                    ForEach(results, id: \.id) { searchSection($0) }
                    ForEach(externalResults) { externalSearchSection($0) }
                } else {
                    deviceSection
                    if !downloadedOnly {
                        serversSection
                        externalSection
                        addSection
                    }
                }
            }
            .overlay {
                if searching, results?.isEmpty ?? true, externalResults.isEmpty {
                    ProgressView()
                } else if let results, results.isEmpty, externalResults.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search all sources")
            .onSubmit(of: .search) { Task { await search() } }
            .onChange(of: query) { // Editing or clearing drops stale results; the in-flight answer is ignored below.
                results = nil
                externalResults = []
                searching = false
            }
    }

    private var deviceSection: some View {
        Section {
            Button {
                importer.requestPicker()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Files")
                        Text("Import CBZ, ZIP, or images from Files and iCloud Drive")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    IconTile(systemName: "folder", color: .blue)
                }
            }
            .foregroundStyle(.primary)
            .accessibilityLabel("Import from Files and iCloud Drive")
        } header: {
            Text("On this device")
        }
    }

    private var serversSection: some View {
        Section {
            ForEach(servers.compactMap(BrowseSource.init)) { SourceRow(source: $0) { path.push($0) } }
                .onDelete(perform: delete)
        } header: {
            Text("Servers")
        } footer: {
            Text("Reader only contacts the OPDS, Komga and Kavita servers you add.")
        }
    }

    @ViewBuilder
    private var externalSection: some View {
        // Typing narrows the list by name; Search then looks inside every source.
        let term = query.trimmingCharacters(in: .whitespaces)
        let shown = installed.filter { term.isEmpty || $0.name.localizedStandardContains(term) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if !shown.isEmpty {
            Section("External") {
                ForEach(shown.map(ExternalPackage.init)) { ExternalSourceRow(package: $0) }
            }
        }
    }

    private func externalSearchSection(_ group: ExternalSearchGroup) -> some View {
        Section(group.package.name) {
            if let failure = group.failure {
                if failure.checkURL != nil {
                    SourceLoadFailure(error: failure, prominent: false) {
                        Task { await search() }
                    } browse: { browser = BrowserRequest(url: $0, packageID: group.package.pkg) }
                } else {
                    Label(failure.message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                }
            }
            let saved = savedSeries.externalByKey
            ForEach(group.items) { series in
                let entry = saved[SavedSeries.externalKey(pkg: group.package.pkg, source: group.source, url: series.url)]
                Button { path.append(ExternalSeriesRoute(pkg: group.package.pkg, source: group.source, series: series, baseURL: group.baseURL)) } label: {
                    HStack(spacing: 12) {
                        ExternalCover(pkg: group.package.pkg, source: group.source, url: series.thumbnail_url)
                            .libraryBadge(entry != nil).frame(width: 44)
                        Text(series.title).lineLimit(2)
                    }
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
                .externalLibraryActions(library, pkg: group.package.pkg, source: group.source, series: series, saved: entry)
            }
        }
    }

    private var addSection: some View {
        Section {
            Button {
                if ProAccess.canAddServer(currentCount: servers.count, isPro: pro.isPro) {
                    showAddServer = true
                } else {
                    showPaywall = true
                }
            } label: {
                Label("Add Server", systemImage: "plus")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .tint(Theme.indigo)
        }
    }

    private func searchSection(_ group: SearchGroup<BrowseHit>) -> some View {
        Section(group.name) {
            if let error = group.error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
            ForEach(group.items) { hit in
                Button { path.push(hit.route) } label: {
                    HStack(spacing: 12) {
                        OPDSThumbnail(url: hit.thumbnail, source: hit.source).frame(width: 44, height: 64)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hit.title).lineLimit(2)
                            if let subtitle = hit.subtitle {
                                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func search() async {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return }
        searching = true
        results = []
        externalResults = []
        let sources = downloadedOnly ? [] : servers.compactMap(BrowseSource.init)
        let packages = downloadedOnly ? [] : installed.map(ExternalPackage.init)
        // Servers and each package show up as they answer. A newer query or a cleared field wins over a slow answer.
        async let external: Void = ExternalBrowseSearch.run(term, in: packages) { groups in
            if term == query.trimmingCharacters(in: .whitespaces) { externalResults = groups }
        }
        let found = await BrowseSearch.run(term, in: sources)
        if term == query.trimmingCharacters(in: .whitespaces) { results = found }
        await external
        if term == query.trimmingCharacters(in: .whitespaces) { searching = false }
    }

    private func delete(at offsets: IndexSet) {
        // Offsets index the visible rows, which skip records with an unparseable URL.
        let ids = Set(offsets.map { servers.compactMap(BrowseSource.init)[$0].id })
        for server in servers where ids.contains(server.id) {
            Keychain.setPassword("", for: server.id)
            modelContext.delete(server)
        }
        try? modelContext.save()
    }
}

/// A source row (name, host) with a trailing "Latest" shortcut when the source has recent additions.
private struct SourceRow: View {
    let source: BrowseSource
    let push: (BrowseRoute) -> Void
    @State private var latest: BrowseRoute?

    var body: some View {
        HStack {
            if let route = source.route {
                Button { push(route) } label: { label(detail: source.detail).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
            } else {
                // Still listed so it can be swiped away (it counts toward the free server limit).
                label(detail: "Key missing — delete and re-add").accessibilityElement(children: .combine)
            }
            if let latest {
                Button("Latest") { push(latest) }
                    .buttonStyle(.borderless)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.indigo)
            }
        }
        .task { latest = await latestRoute() }
    }

    private func label(detail: String) -> some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.name)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            } icon: {
                IconTile(systemName: source.kind == .opds ? "dot.radiowaves.up.forward" : "server.rack",
                         color: source.kind == .opds ? .orange : source.kind == .komga ? .green : .blue)
            }
            Spacer(minLength: 0)
        }
    }

    /// Komga always has one; OPDS and Kavita only when the root feed lists a "New" or "Latest" catalog.
    private func latestRoute() async -> BrowseRoute? {
        if let komga = source.komga { return .komgaLatest(komga) }
        guard let root = source.catalogRoot,
              let feed = try? await ServerClient.feed(root, source: source.source),
              let entry = feed.latest, let url = entry.navigation else { return nil }
        return .opds(OPDSLocation(source: source.source, url: url, title: entry.title))
    }
}
