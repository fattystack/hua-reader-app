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
    @State private var memory = BrowseSourceMemory.load()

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
            .navigationDestination(for: ExternalSourceRoute.self) { route in
                ExternalSourceView(route: route)
                    .onAppear { recordOpen(BrowseSourceMemory.externalID(route.pkg)) }
            }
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

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var sourcesList: some View {
        let rows = listRows
        let sections = BrowseCatalog.sections(rows.map(\.entry), matching: searchTerm)
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.entry.id, $0) })
        return List {
            if !downloadedOnly { BrowseModePicker(migrating: $migrating) } // Migrate needs servers.
            if let results {
                ForEach(results, id: \.id) { searchSection($0) }
                ForEach(externalResults) { externalSearchSection($0) }
            } else {
                if !searchTerm.isEmpty { searchAllRow }
                ForEach(sections) { section in
                    sourceSection(section, rows: byID)
                }
                if !downloadedOnly, searchTerm.isEmpty { addSection }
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

    /// The row that runs the same search as submitting the field, shown while a query is being typed.
    private var searchAllRow: some View {
        let term = searchTerm
        let title = "Search all sources for \"\(term)\""
        return Section {
            Button {
                Task { await search() }
            } label: {
                Label(title, systemImage: "magnifyingglass")
                    .fontWeight(.semibold)
                    .lineLimit(3)
            }
            .accessibilityLabel(title)
            .accessibilityIdentifier("search-all-sources")
        }
    }

    private func sourceSection(_ section: BrowseCatalogSection, rows: [String: SourceListRow]) -> some View {
        Section {
            ForEach(section.entries) { entry in
                if let row = rows[entry.id] { listRow(row) }
            }
        } header: {
            Text(section.title)
        }
    }

    @ViewBuilder
    private func listRow(_ row: SourceListRow) -> some View {
        switch row.content {
        case .local:
            filesRow.browsePins(pinned: row.entry.isPinned) { togglePin(row.entry.id) }
        case .server(let source):
            SourceRow(source: source) { route in
                recordOpen(row.entry.id)
                path.push(route)
            }
            .browsePins(pinned: row.entry.isPinned, delete: { delete(source) }) { togglePin(row.entry.id) }
        case .external(let package):
            ExternalSourceRow(package: package)
                .browsePins(pinned: row.entry.isPinned) { togglePin(row.entry.id) }
        }
    }

    private var filesRow: some View {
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
    }

    private var listRows: [SourceListRow] {
        var rows = [SourceListRow(entry: catalogEntry(
            id: BrowseSourceMemory.localID, name: "Files",
            detail: "Import CBZ, ZIP, or images from Files and iCloud Drive", kind: .local, tracksOpens: false
        ), content: .local)]
        guard !downloadedOnly else { return rows }
        for source in servers.compactMap(BrowseSource.init) {
            let missing = source.route == nil ? "Key missing — delete and re-add" : nil
            rows.append(SourceListRow(entry: catalogEntry(
                id: BrowseSourceMemory.serverID(source.id), name: source.name,
                detail: [source.detail, missing].compactMap { $0 }.joined(separator: " "),
                kind: BrowseSourceKind(source.kind), tracksOpens: true
            ), content: .server(source)))
        }
        for record in installed {
            let package = ExternalPackage(record)
            let detail = [package.lang, package.sourceCount > 1 ? ExternalSources.count(package.sourceCount, "source") : nil]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            rows.append(SourceListRow(entry: catalogEntry(
                id: BrowseSourceMemory.externalID(package.pkg), name: package.name, detail: detail, kind: .external, tracksOpens: true
            ), content: .external(package)))
        }
        return rows
    }

    /// Files is a picker, not a catalog, so opening it does not count as a recent source.
    private func catalogEntry(id: String, name: String, detail: String, kind: BrowseSourceKind, tracksOpens: Bool) -> BrowseCatalogEntry {
        BrowseCatalogEntry(
            id: id, name: name, detail: detail, kind: kind,
            pinIndex: memory.pinIndex(id), openedAt: tracksOpens ? memory.openedAt[id] : nil
        )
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
                .buttonStyle(.coverPress)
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
        } footer: {
            Text("Reader only contacts the OPDS, Komga and Kavita servers you add.")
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
        let term = searchTerm
        guard !term.isEmpty else { return }
        searching = true
        results = []
        externalResults = []
        let sources = downloadedOnly ? [] : servers.compactMap(BrowseSource.init)
        let packages = downloadedOnly ? [] : installed.map(ExternalPackage.init)
        // Servers and each package show up as they answer. A newer query or a cleared field wins over a slow answer.
        async let external: Void = ExternalBrowseSearch.run(term, in: packages) { groups in
            if term == searchTerm { externalResults = groups }
        }
        let found = await BrowseSearch.run(term, in: sources)
        if term == searchTerm { results = found }
        await external
        if term == searchTerm { searching = false }
    }

    private func togglePin(_ id: String) {
        var next = memory
        next.togglePin(id)
        next.save()
        memory = next
    }

    private func recordOpen(_ id: String) {
        var next = memory
        next.recordOpen(id)
        next.save()
        memory = next
    }

    private func delete(_ source: BrowseSource) {
        var next = memory
        next.remove(BrowseSourceMemory.serverID(source.id))
        next.save()
        memory = next
        for server in servers where server.id == source.id {
            Keychain.setPassword("", for: server.id)
            modelContext.delete(server)
        }
        try? modelContext.save()
    }
}

/// One Browse row, plus the plain values the catalog grouper needs.
private struct SourceListRow: Identifiable {
    enum Content {
        case local
        case server(BrowseSource)
        case external(ExternalPackage)
    }

    let entry: BrowseCatalogEntry
    let content: Content
    var id: String { entry.id }
}

private extension View {
    /// Pin from a leading swipe or a long-press. Delete, when there is one, stays on the trailing swipe.
    func browsePins(pinned: Bool, delete: (() -> Void)? = nil, toggle: @escaping () -> Void) -> some View {
        modifier(BrowsePinActions(pinned: pinned, delete: delete, toggle: toggle))
    }
}

private struct BrowsePinActions: ViewModifier {
    let pinned: Bool
    let delete: (() -> Void)?
    let toggle: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        let row = content
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin", action: toggle)
                    .tint(Theme.indigo)
            }
            .contextMenu {
                Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin", action: toggle)
            }
        if let delete {
            row.swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button("Delete", role: .destructive, action: delete)
            }
        } else {
            row
        }
    }
}

/// A source row (name, host) with a trailing "Latest" shortcut when the source has recent additions.
private struct SourceRow: View {
    let source: BrowseSource
    let push: (BrowseRoute) -> Void
    @State private var latest: BrowseRoute?

    init(source: BrowseSource, push: @escaping (BrowseRoute) -> Void) {
        self.source = source
        self.push = push
        // Komga always has Latest, so the button is visible on the first frame.
        _latest = State(initialValue: source.komga.map { .komgaLatest($0) })
    }

    var body: some View {
        HStack {
            if let route = source.route {
                Button { push(route) } label: { label(detail: source.detail).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
            } else {
                // Still listed so it can be swiped away (it counts toward the free server limit).
                label(detail: "Key missing — delete and re-add").accessibilityElement(children: .combine)
            }
            if source.komga != nil || source.catalogRoot != nil { latestSlot }
        }
        .task {
            guard source.komga == nil, source.catalogRoot != nil else { return }
            latest = await latestRoute()
        }
    }

    /// The button's width is reserved before the catalog answers, so the title never reflows and the next rows never move down.
    private var latestSlot: some View {
        Button("Latest") { if let latest { push(latest) } }
            .buttonStyle(.borderless)
            .fontWeight(.semibold)
            .foregroundStyle(Theme.indigo)
            .layoutPriority(1)
            .opacity(latest == nil ? 0 : 1)
            .allowsHitTesting(latest != nil)
            .accessibilityHidden(latest == nil)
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
