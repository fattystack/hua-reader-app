import ReaderCore
import SwiftData
import SwiftUI

/// Extensions and Migrate live in Browse's menu, not in the source list or onboarding.
private enum BrowseTool: Hashable {
    case extensions, migrate
}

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
    @State private var library = ExternalLibraryController()
    @State private var browser: BrowserRequest?
    @Query(filter: #Predicate<SavedSeries> { $0.inLibrary && $0.externalPkg != nil }) private var savedSeries: [SavedSeries]
    @State private var memory = BrowseSourceMemory.load()

    var body: some View {
        NavigationStack(path: $path) {
            sourcesList
            .navigationTitle("Browse")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Extensions") { path.append(BrowseTool.extensions) }
                            .accessibilityIdentifier("extensions-menu")
                        if !downloadedOnly {
                            Button("Migrate") { path.append(BrowseTool.migrate) }
                                .accessibilityIdentifier("migrate-menu")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Browse actions")
                }
            }
            .navigationDestination(for: BrowseTool.self) { tool in
                switch tool {
                case .extensions: ExternalSourcesView()
                case .migrate: MigrateView()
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
        let ordered = sections.flatMap(\.entries)
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.entry.id, $0) })
        return List {
            if let results {
                ForEach(results, id: \.id) { searchSection($0) }
                ForEach(externalResults) { externalSearchSection($0) }
            } else {
                if !searchTerm.isEmpty { searchAllRow }
                Section {
                    ForEach(ordered) { entry in
                        if let row = byID[entry.id] { listRow(row) }
                    }
                    // v3: 16pt sides; two-line rows reach the 58pt minimum instead of growing past it.
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    if !downloadedOnly, searchTerm.isEmpty { addServerRow }
                } header: {
                    ListHeader("Your sources")
                } footer: {
                    if searchTerm.isEmpty {
                        Text("Extensions and Migrate are in \(Image(systemName: "ellipsis"))")
                    }
                }
            }
        }
        .environment(\.defaultMinListRowHeight, 58) // v3 source rows
        .contentMargins(.horizontal, Theme.margin, for: .scrollContent)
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

    @ViewBuilder
    private func listRow(_ row: SourceListRow) -> some View {
        switch row.content {
        case .local:
            filesRow.browsePins(pinned: row.entry.isPinned) { togglePin(row.entry.id) }
        case .server(let source):
            SourceRow(source: source, pinned: row.entry.isPinned, onPin: { togglePin(row.entry.id) }) { route in
                recordOpen(row.entry.id)
                path.push(route)
            }
            .browsePins(pinned: row.entry.isPinned, delete: { delete(source) }, menu: false) { togglePin(row.entry.id) }
        case .external(let package):
            ExternalSourceRow(package: package)
                .browsePins(pinned: row.entry.isPinned) { togglePin(row.entry.id) }
        }
    }

    private var filesRow: some View {
        Button {
            importer.requestPicker()
        } label: {
            SourceLine(
                name: "Files",
                detail: "Import CBZ, ZIP, or images from Files and iCloud Drive"
            )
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

    private var addServerRow: some View {
        Button {
            if ProAccess.canAddServer(currentCount: servers.count, isPro: pro.isPro) {
                showAddServer = true
            } else {
                showPaywall = true
            }
        } label: {
            Text("Add Server")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tint(Theme.accent)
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
    func browsePins(pinned: Bool, delete: (() -> Void)? = nil, menu: Bool = true, toggle: @escaping () -> Void) -> some View {
        modifier(BrowsePinActions(pinned: pinned, delete: delete, menu: menu, toggle: toggle))
    }
}

private struct BrowsePinActions: ViewModifier {
    let pinned: Bool
    let delete: (() -> Void)?
    var menu: Bool
    let toggle: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        let pinnedRow = content
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin", action: toggle)
                    .tint(Theme.secondary)
            }
        let row = applyMenu(pinnedRow)
        if let delete {
            row.swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button("Delete", role: .destructive, action: delete)
            }
        } else {
            row
        }
    }

    @ViewBuilder
    private func applyMenu<Row: View>(_ row: Row) -> some View {
        if menu {
            row.contextMenu {
                Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin", action: toggle)
            }
        } else {
            row
        }
    }
}

/// One source name and its detail, with the colored initial the list uses for every source.
struct SourceLine: View {
    let name: String
    let detail: String
    /// Navigation links draw their own chevron.
    var showsChevron = true

    var body: some View {
        HStack(spacing: 14) {
            SourceInitialTile(name: name)
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                    .font(.callout)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Separator starts under the name, not under the tile's letter.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A source row (name, host). Latest stays in the long-press menu so the row itself stays a single line.
private struct SourceRow: View {
    let source: BrowseSource
    var pinned: Bool
    var onPin: () -> Void
    let push: (BrowseRoute) -> Void
    @State private var latest: BrowseRoute?

    init(source: BrowseSource, pinned: Bool, onPin: @escaping () -> Void, push: @escaping (BrowseRoute) -> Void) {
        self.source = source
        self.pinned = pinned
        self.onPin = onPin
        self.push = push
        // Komga always has Latest, so the menu item is there on the first frame.
        _latest = State(initialValue: source.komga.map { .komgaLatest($0) })
    }

    var body: some View {
        sourceBody
            .contextMenu {
                Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin", action: onPin)
                if let latest { Button("Latest", systemImage: "clock") { push(latest) } }
            }
            .task {
                guard source.komga == nil, source.catalogRoot != nil else { return }
                latest = await latestRoute()
            }
    }

    @ViewBuilder
    private var sourceBody: some View {
        if let route = source.route {
            Button { push(route) } label: { label(detail: source.detail).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel("\(source.name), \(source.detail)")
        } else {
            // Still listed so it can be swiped away (it counts toward the free server limit).
            label(detail: "Key missing — delete and re-add")
                .accessibilityLabel("\(source.name), Key missing — delete and re-add")
        }
    }

    private func label(detail: String) -> some View {
        SourceLine(name: source.name, detail: detail)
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
