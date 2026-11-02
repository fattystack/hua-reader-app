import ReaderCore
import SwiftData
import SwiftUI

/// Migrate lives in Browse's ⋯ menu (UX 12). Extensions has its own row above the source lists.
private enum BrowseTool: Hashable {
    case extensions, migrate
}

/// v4 source row metrics: 14pt sides, a 32pt tile, 12pt to the text. The hairline between rows is inset to the text.
private enum BrowseRow {
    static let padding: CGFloat = 14
    static let tile: CGFloat = 32
    static let gap: CGFloat = 12
    static var textInset: CGFloat { padding + tile + gap }
}

struct BrowseView: View {
    @Environment(ImportController.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ServerRecord.createdAt) private var servers: [ServerRecord]
    @Query(sort: \InstalledExtensionRecord.name) private var allInstalled: [InstalledExtensionRecord]
    private var installed: [InstalledExtensionRecord] { allInstalled.filter(\.hasFile) }
    @Query(sort: \InstalledNovelPluginRecord.name) private var allNovelPlugins: [InstalledNovelPluginRecord]
    @AppStorage(Labs.novelsKey) private var novelsOn = false
    /// Installed novel plugins, shown only while More > Labs > Light novels is on.
    private var novelPlugins: [InstalledNovelPluginRecord] {
        guard novelsOn, !downloadedOnly else { return [] }
        return allNovelPlugins.filter(\.hasFile).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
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
    @State private var memory = BrowseSourceMemory.load()
    @State private var hiddenLanguages = BrowseLanguages.load()

    private static let filesDetail = "On this device"

    var body: some View {
        NavigationStack(path: $path) {
            content
            .themedPage()
            .navigationTitle("Browse")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    languagesMenu
                    if !downloadedOnly { actionsMenu }
                }
            }
            .navigationDestination(for: BrowseTool.self) { tool in
                switch tool {
                case .extensions: ExternalSourcesView()
                case .migrate: MigrateView()
                }
            }
            .navigationDestination(for: SourceSettingsRoute.self) { SourceSettingsView(route: $0, memory: $memory) }
            .navigationDestination(for: OPDSLocation.self) { OPDSFeedView(location: $0) }
            .navigationDestination(for: OPDSBook.self) { OPDSBookView(book: $0) }
            .komgaDestinations()
            .navigationDestination(for: ExternalSourceRoute.self) { ExternalSourceView(route: $0) }
            .navigationDestination(for: ExternalSeriesRoute.self) { ExternalSeriesView(route: $0) }
            .navigationDestination(for: NovelPluginSourceRoute.self) { NovelPluginSourceView(route: $0) }
            .navigationDestination(for: NovelPluginNovelRoute.self) { NovelPluginNovelView(route: $0) }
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

    // MARK: Toolbar

    /// The globe: one check per language among the installed sources. An unchecked language leaves the list and the search.
    private var languagesMenu: some View {
        Menu {
            if languages.isEmpty {
                Text("Install an extension to choose source languages")
            } else {
                ForEach(languages, id: \.label) { language in
                    Toggle(language.name, isOn: Binding(
                        get: { !hiddenLanguages.contains(language.label) },
                        set: { setLanguage(language.label, shown: $0) }
                    ))
                }
            }
        } label: {
            Image(systemName: "globe")
                .font(.body.weight(.medium))
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Source languages")
    }

    private var actionsMenu: some View {
        Menu {
            Button("Migrate") { path.append(BrowseTool.migrate) }
                .accessibilityIdentifier("migrate-menu")
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Browse actions")
    }

    private struct SourceLanguage: Hashable {
        let label: String
        let name: String
    }

    private var languages: [SourceLanguage] {
        Set(installed.map(\.lang))
            .map { SourceLanguage(label: $0, name: BrowseLanguages.name($0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func setLanguage(_ label: String, shown: Bool) {
        var next = hiddenLanguages
        if shown { next.remove(label) } else { next.insert(label) }
        BrowseLanguages.save(next)
        hiddenLanguages = next
    }

    /// Installed packages in a language the globe leaves on. The list and the search use the same set.
    private var visiblePackages: [ExternalPackage] {
        installed.filter { !hiddenLanguages.contains($0.lang) }.map(ExternalPackage.init)
    }

    // MARK: Content

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var content: some View {
        ScrollView {
            // Lazy: global search can return hundreds of results across sources, and each row starts loading its
            // cover as soon as it is built.
            LazyVStack(alignment: .leading, spacing: 0) {
                BrowseSearchField(text: $query) { Task { await search() } }
                    .padding(.horizontal, Theme.margin)
                    .padding(.top, 8)
                if let results {
                    SourceSearchSections(servers: results, extensions: externalResults, library: library) { target in
                        switch target {
                        case .server(let route): path.push(route)
                        case .external(let route): path.append(route)
                        }
                    } retry: {
                        Task { await search() }
                    } browse: {
                        browser = $0
                    }
                } else {
                    sourceLists
                }
            }
            .padding(.bottom, Theme.sectionGap)
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if searching, results?.isEmpty ?? true, externalResults.isEmpty {
                ProgressView()
            } else if let results, results.isEmpty, externalResults.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .onChange(of: query) { // Editing or clearing drops stale results; the in-flight answer is ignored below.
            results = nil
            externalResults = []
            searching = false
        }
    }

    @ViewBuilder
    private var sourceLists: some View {
        let rows = listRows
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.entry.id, $0) })
        let filtering = !searchTerm.isEmpty
        if filtering {
            searchAllRow
        } else {
            extensionsRow
                .padding(.horizontal, Theme.margin)
                .padding(.top, Theme.margin)
        }
        ForEach(sections(rows)) { section in
            sectionHeader(section.title)
            BrowseCard {
                ForEach(Array(section.entries.enumerated()), id: \.element.id) { index, entry in
                    if let row = byID[entry.id] { listRow(row, hairline: index > 0) }
                }
                if section.group == .all, !filtering, !downloadedOnly {
                    addServerRow(hairline: !section.entries.isEmpty)
                }
            }
        }
        let novels = novelPlugins.filter { !filtering || $0.name.localizedStandardContains(searchTerm) }
        if !novels.isEmpty {
            sectionHeader("Novel sources")
            BrowseCard {
                ForEach(Array(novels.enumerated()), id: \.element.pluginID) { index, plugin in
                    novelPluginRow(plugin, hairline: index > 0)
                }
            }
        }
    }

    private func novelPluginRow(_ plugin: InstalledNovelPluginRecord, hairline: Bool) -> some View {
        let icon = NovelPluginRepo.webURL(plugin.iconURL)
        let detail = plugin.lang.isEmpty ? "Novels" : plugin.lang
        return Button {
            path.append(NovelPluginSourceRoute(pluginID: plugin.pluginID, name: plugin.name, icon: icon))
        } label: {
            SourceLine(name: plugin.name, detail: detail) {
                SourceIcon(url: icon, name: plugin.name, size: BrowseRow.tile)
            }
            .browseRow(hairline: hairline)
        }
        .buttonStyle(.browseRow)
        .accessibilityLabel("\(plugin.name), \(detail)")
        .accessibilityIdentifier("novel-source-\(plugin.pluginID)")
    }

    /// Pinned, then Manga sources. When every source is pinned, Manga sources still holds the Add Server row.
    private func sections(_ rows: [SourceListRow]) -> [BrowseCatalogSection] {
        var sections = BrowseCatalog.sections(rows.map(\.entry), matching: searchTerm)
        if searchTerm.isEmpty, !downloadedOnly, !sections.contains(where: { $0.group == .all }) {
            sections.append(BrowseCatalogSection(group: .all, entries: []))
        }
        return sections
    }

    private func sectionHeader(_ title: String) -> some View {
        BrowseSectionHeader(title: title)
    }

    /// One row that opens the Extensions manager, with the number of installed sources that have an update waiting.
    private var extensionsRow: some View {
        let updates = installed.filter(\.hasUpdate).count + novelPlugins.filter(\.hasUpdate).count
        let shape = RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous)
        return Button {
            path.append(BrowseTool.extensions)
        } label: {
            HStack(spacing: BrowseRow.gap) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .frame(width: BrowseRow.tile, height: BrowseRow.tile)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Extensions")
                        .font(Theme.row.weight(.semibold))
                    if updates > 0 {
                        Text("\(ExternalSources.count(updates, "update")) available")
                            .font(Theme.caption)
                            .foregroundStyle(Theme.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RowChevron()
            }
            .padding(BrowseRow.padding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.browseRow)
        .clipShape(shape)
        .background(Theme.surface, in: shape)
        .accessibilityIdentifier("extensions-row")
    }

    /// The row that runs the same search as submitting the field, shown while a query is being typed.
    private var searchAllRow: some View {
        let title = "Search all sources for \"\(searchTerm)\""
        return BrowseCard {
            Button {
                Task { await search() }
            } label: {
                HStack(spacing: BrowseRow.gap) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.label)
                        .frame(width: BrowseRow.tile, height: BrowseRow.tile)
                        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    Text(title)
                        .font(Theme.row.weight(.semibold))
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .browseRow(hairline: false)
            }
            .buttonStyle(.browseRow)
            .accessibilityLabel(title)
            .accessibilityIdentifier("search-all-sources")
        }
        .padding(.top, Theme.margin)
    }

    // MARK: Source rows

    @ViewBuilder
    private func listRow(_ row: SourceListRow, hairline: Bool) -> some View {
        let pinned = row.entry.isPinned
        switch row.content {
        case .local:
            Button {
                importer.requestPicker()
            } label: {
                SourceLine(name: "Files", detail: Self.filesDetail)
                    .browseRow(hairline: hairline)
            }
            .buttonStyle(.browseRow)
            .accessibilityLabel("Import from Files and iCloud Drive")
            .contextMenu { pinButton(row.entry.id, pinned: pinned) }
        case .server(let source):
            SourceRow(source: source, pinned: pinned, hairline: hairline) { route in
                path.push(route)
            } pin: {
                togglePin(row.entry.id)
            } settings: {
                path.append(SourceSettingsRoute.server(source.id))
            }
        case .external(let package):
            Button {
                path.append(ExternalSourceRoute(pkg: package.pkg, name: package.name, icon: package.icon))
            } label: {
                SourceLine(name: package.name, detail: row.entry.detail) {
                    SourceIcon(url: package.icon, file: package.iconFile, name: package.name, size: BrowseRow.tile)
                }
                .browseRow(hairline: hairline)
            }
            .buttonStyle(.browseRow)
            .accessibilityLabel("\(package.name), \(row.entry.detail)")
            .accessibilityIdentifier("external-source-\(package.pkg)")
            .contextMenu {
                Button("Latest", systemImage: "clock") {
                    path.append(ExternalSourceRoute(pkg: package.pkg, name: package.name, icon: package.icon, latest: true))
                }
                pinButton(row.entry.id, pinned: pinned)
                Button("Source settings", systemImage: "gearshape") { path.append(SourceSettingsRoute.external(package.pkg)) }
            }
        }
    }

    private func pinButton(_ id: String, pinned: Bool) -> some View {
        Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") { togglePin(id) }
    }

    private func addServerRow(hairline: Bool) -> some View {
        Button {
            if ProAccess.canAddServer(currentCount: servers.count, isPro: pro.isPro) {
                showAddServer = true
            } else {
                showPaywall = true
            }
        } label: {
            SourceLine(name: "Add server", detail: "Komga, Kavita, or an OPDS catalog", showsChevron: false) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .frame(width: BrowseRow.tile, height: BrowseRow.tile)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .browseRow(hairline: hairline)
        }
        .buttonStyle(.browseRow)
        .accessibilityLabel("Add server")
    }

    private var listRows: [SourceListRow] {
        var rows = [SourceListRow(entry: catalogEntry(
            id: BrowseSourceMemory.localID, name: "Files", detail: Self.filesDetail, kind: .local
        ), content: .local)]
        guard !downloadedOnly else { return rows }
        for source in servers.compactMap(BrowseSource.init) {
            let missing = source.route == nil ? "Key missing — delete and re-add" : nil
            rows.append(SourceListRow(entry: catalogEntry(
                id: BrowseSourceMemory.serverID(source.id), name: source.name,
                detail: [source.detail, missing].compactMap { $0 }.joined(separator: " "),
                kind: BrowseSourceKind(source.kind)
            ), content: .server(source)))
        }
        for package in visiblePackages {
            let detail = [BrowseLanguages.name(package.lang), package.sourceCount > 1 ? ExternalSources.count(package.sourceCount, "source") : nil]
                .compactMap { $0 }.joined(separator: " · ")
            rows.append(SourceListRow(entry: catalogEntry(
                id: BrowseSourceMemory.externalID(package.pkg), name: package.name, detail: detail, kind: .external
            ), content: .external(package)))
        }
        return rows
    }

    private func catalogEntry(id: String, name: String, detail: String, kind: BrowseSourceKind) -> BrowseCatalogEntry {
        BrowseCatalogEntry(id: id, name: name, detail: detail, kind: kind, pinIndex: memory.pinIndex(id))
    }

    private func search() async {
        let term = searchTerm
        guard !term.isEmpty else { return }
        searching = true
        results = []
        externalResults = []
        let sources = downloadedOnly ? [] : servers.compactMap(BrowseSource.init)
        let packages = downloadedOnly ? [] : visiblePackages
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
}

/// Where a search hit leads.
enum SourceSearchTarget: Hashable {
    case server(BrowseRoute)
    case external(ExternalSeriesRoute)
}

/// The answers to a search of every source, a section per source: the servers, then each extension as it answers. Browse
/// shows them under its search field; holding a title on a series page shows them on a page of their own
/// (`GlobalSearchView`). Holding an extension's result adds it to the Library, as in Browse.
struct SourceSearchSections: View {
    let servers: [SearchGroup<BrowseHit>]
    let extensions: [ExternalSearchGroup]
    let library: ExternalLibraryController
    let open: (SourceSearchTarget) -> Void
    /// Searches again: after a bot check, or Try again.
    let retry: () -> Void
    let browse: (BrowserRequest) -> Void
    @Query(filter: #Predicate<SavedSeries> { $0.inLibrary && $0.externalPkg != nil }) private var savedSeries: [SavedSeries]

    var body: some View {
        ForEach(servers, id: \.id) { group in
            BrowseSectionHeader(title: group.name)
            BrowseCard {
                if let error = group.error { failureRow(error) }
                ForEach(Array(group.items.enumerated()), id: \.element.id) { index, hit in
                    Button { open(.server(hit.route)) } label: {
                        HStack(spacing: BrowseRow.gap) {
                            OPDSThumbnail(url: hit.thumbnail, source: hit.source).frame(width: 44, height: 64)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hit.title).font(Theme.row).lineLimit(2)
                                if let subtitle = hit.subtitle {
                                    Text(subtitle).font(Theme.caption).foregroundStyle(Theme.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 8)
                        .browseRow(hairline: index > 0 || group.error != nil, inset: BrowseRow.padding + 44 + BrowseRow.gap)
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.browseRow)
                }
            }
        }
        ForEach(extensions) { externalSection($0) }
    }

    @ViewBuilder
    private func externalSection(_ group: ExternalSearchGroup) -> some View {
        BrowseSectionHeader(title: group.package.name)
        BrowseCard {
            if let failure = group.failure {
                if failure.checkURL != nil {
                    SourceLoadFailure(error: failure, prominent: false, retry: retry) {
                        browse(BrowserRequest(url: $0, packageID: group.package.pkg))
                    }
                    .browseRow(hairline: false)
                } else {
                    failureRow(failure.message)
                }
            }
            let saved = savedSeries.externalByKey
            ForEach(Array(group.items.enumerated()), id: \.element.id) { index, series in
                let entry = saved[SavedSeries.externalKey(pkg: group.package.pkg, source: group.source, url: series.url)]
                Button {
                    open(.external(ExternalSeriesRoute(pkg: group.package.pkg, source: group.source, series: series, baseURL: group.baseURL)))
                } label: {
                    HStack(spacing: BrowseRow.gap) {
                        ExternalCover(pkg: group.package.pkg, source: group.source, url: series.thumbnail_url, radius: Theme.thumbRadius)
                            .libraryBadge(entry != nil).frame(width: 44)
                        Text(series.title).font(Theme.row).lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 8)
                    .browseRow(hairline: index > 0 || group.failure != nil, inset: BrowseRow.padding + 44 + BrowseRow.gap)
                    .accessibilityElement(children: .combine)
                }
                .externalLibraryActions(
                    library, pkg: group.package.pkg, source: group.source, series: series, saved: entry, style: .browseRow
                )
            }
        }
    }

    private func failureRow(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(Theme.caption)
            .foregroundStyle(Theme.secondary)
            .browseRow(hairline: false)
    }
}

/// A section title in Browse and in search results.
private struct BrowseSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(Theme.sectionHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.margin)
            .padding(.top, Theme.sectionGap)
            .padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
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

// MARK: - v4 pieces

/// The in-content search field: magnifier, 17pt placeholder, and a clear button once there is text.
private struct BrowseSearchField: View {
    @Binding var text: String
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.secondary)
                .accessibilityHidden(true)
            TextField("Search all sources", text: $text)
                .font(.body)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit(onSubmit)
                .accessibilityLabel("Search all sources")
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 32, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear text")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, text.isEmpty ? 12 : 4)
        .frame(height: 44)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
    }
}

/// An inset grouped card: rows on the surface colour, r16 corners, 20pt side margins.
private struct BrowseCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous)
        VStack(spacing: 0) { content }
            .clipShape(shape)
            .background(Theme.surface, in: shape)
            .padding(.horizontal, Theme.margin)
    }
}

/// Rows highlight while pressed instead of dimming, so a card keeps its fill.
private struct BrowseRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Theme.label.opacity(0.08) : .clear)
    }
}

private extension ButtonStyle where Self == BrowseRowStyle {
    static var browseRow: BrowseRowStyle { BrowseRowStyle() }
}

private extension View {
    /// A row inside a `BrowseCard`: 14pt sides, 60pt tall, and a hairline above it inset to the text.
    func browseRow(hairline: Bool, inset: CGFloat = BrowseRow.textInset) -> some View {
        padding(.horizontal, BrowseRow.padding)
            .frame(maxWidth: .infinity, minHeight: Theme.sourceRowHeight, alignment: .leading)
            .contentShape(Rectangle())
            .overlay(alignment: .top) {
                if hairline {
                    Rectangle().fill(Theme.separator)
                        .frame(height: Theme.hairline)
                        .padding(.leading, inset)
                }
            }
    }
}

/// The v4 row chevron.
struct RowChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.chevron)
            .accessibilityHidden(true)
    }
}

/// A source's tile, its name over its language or host, and a chevron: the v4 row body. Migrate lists series with it too.
struct SourceLine<Tile: View>: View {
    let name: String
    let detail: String
    /// Navigation links draw their own chevron.
    var showsChevron = true
    @ViewBuilder let tile: Tile

    var body: some View {
        HStack(spacing: BrowseRow.gap) {
            tile
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(Theme.row.weight(.medium))
                    .lineLimit(1)
                if !detail.isEmpty {
                    Text(detail)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // In a list, the separator starts under the name, not under the tile.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            if showsChevron { RowChevron() }
        }
        .accessibilityElement(children: .combine)
    }
}

extension SourceLine where Tile == SourceInitialTile {
    /// A row for a source without an icon: its initial on a raised tile.
    init(name: String, detail: String, showsChevron: Bool = true) {
        self.init(name: name, detail: detail, showsChevron: showsChevron) { SourceInitialTile(name: name, size: BrowseRow.tile) }
    }
}

/// A server row. Latest is in the long-press menu: Komga always has one; OPDS and Kavita once the root feed lists it.
private struct SourceRow: View {
    let source: BrowseSource
    var pinned: Bool
    var hairline: Bool
    let push: (BrowseRoute) -> Void
    let pin: () -> Void
    let settings: () -> Void
    @State private var latest: BrowseRoute?

    init(
        source: BrowseSource, pinned: Bool, hairline: Bool,
        push: @escaping (BrowseRoute) -> Void, pin: @escaping () -> Void, settings: @escaping () -> Void
    ) {
        self.source = source
        self.pinned = pinned
        self.hairline = hairline
        self.push = push
        self.pin = pin
        self.settings = settings
        // Komga always has Latest, and an OPDS or Kavita root asked earlier this launch is remembered, so the menu
        // item is there on the first frame.
        _latest = State(initialValue: source.komga.map { BrowseRoute.komgaLatest($0) } ?? BrowseLatestCatalogs.known(Self.latestKey(source))?.route)
    }

    var body: some View {
        sourceBody
            .contextMenu {
                if let latest { Button("Latest", systemImage: "clock") { push(latest) } }
                Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin", action: pin)
                Button("Source settings", systemImage: "gearshape", action: settings)
            }
            .task {
                // Once per launch: the row appears again on every scroll and tab switch, and a root feed rarely changes.
                let key = Self.latestKey(source)
                guard source.komga == nil, source.catalogRoot != nil, BrowseLatestCatalogs.known(key) == nil else { return }
                guard let found = await latestRoute() else { return } // not reached: asked again next time
                BrowseLatestCatalogs.remember(found.route, for: key)
                latest = found.route
            }
    }

    @ViewBuilder
    private var sourceBody: some View {
        if let route = source.route {
            Button { push(route) } label: {
                SourceLine(name: source.name, detail: source.detail).browseRow(hairline: hairline)
            }
            .buttonStyle(.browseRow)
            .accessibilityLabel("\(source.name), \(source.detail)")
        } else {
            // Still listed so Source settings can delete it (it counts toward the free server limit).
            SourceLine(name: source.name, detail: "Key missing — delete and re-add").browseRow(hairline: hairline)
                .accessibilityLabel("\(source.name), Key missing — delete and re-add")
        }
    }

    private static func latestKey(_ source: BrowseSource) -> String {
        "\(source.source.id.uuidString)\n\(source.catalogRoot?.absoluteString ?? "")"
    }

    /// Komga always has one; OPDS and Kavita only when the root feed lists a "New" or "Latest" catalog.
    /// Nil when the root feed couldn't be read; a found answer with no route is a feed without one.
    private func latestRoute() async -> BrowseLatestCatalogs.Found? {
        if let komga = source.komga { return BrowseLatestCatalogs.Found(route: .komgaLatest(komga)) }
        guard let root = source.catalogRoot, let feed = try? await ServerClient.feed(root, source: source.source) else { return nil }
        guard let entry = feed.latest, let url = entry.navigation else { return BrowseLatestCatalogs.Found(route: nil) }
        return BrowseLatestCatalogs.Found(route: .opds(OPDSLocation(source: source.source, url: url, title: entry.title)))
    }
}

/// The Latest catalog each OPDS and Kavita server's root feed lists, asked once per launch.
@MainActor
enum BrowseLatestCatalogs {
    struct Found {
        let route: BrowseRoute?
    }

    private static var found: [String: Found] = [:]

    /// Nil when this root hasn't been asked yet this launch.
    static func known(_ key: String) -> Found? { found[key] }

    static func remember(_ route: BrowseRoute?, for key: String) { found[key] = Found(route: route) }
}
