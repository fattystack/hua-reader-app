import ReaderCore
import SwiftData
import SwiftUI

/// Pushed by value: a closure-pushed page would stay on top of any value route opened from it.
/// Both land on the same Updates page (UX 17); the case picks the segment.
enum LibraryPage: Hashable { case history, updates }

struct LocalSeriesRoute: Hashable {
    var name: String
    /// The downloaded files that belong to this card. Empty falls back to every file with `name`.
    var chapterIDs: [UUID] = []
}

struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(ImportController.self) private var importer
    @Environment(WatchedFolderController.self) private var watched

    @AppStorage("librarySort") private var sortRaw = LibrarySort.dateAdded.rawValue
    @AppStorage("categoryFilter") private var filterRaw = CategoryFilter.all.storageKey
    @AppStorage("libraryGrid") private var isGrid = true
    @AppStorage("libraryUnreadOnly") private var unreadOnly = false
    @AppStorage("librarySource") private var sourceRaw = ""
    @AppStorage(LibraryScreenState.storageKey) private var stateRaw = ""
    /// More > Labs > Light novels. On, the title opens a Manga / Novels dropdown and the Library shows one side at a time.
    @AppStorage(Labs.novelsKey) private var novelsOn = false

    @State private var query = ""
    /// The search field under the bar has the keyboard. Search in the header pill gives it focus; Cancel takes it away.
    @FocusState private var searchFocused: Bool
    @State private var showOptions = false
    /// The header pill is expanded. Closes on navigation and when the tab goes away (UX 16).
    @State private var menuOpen = false
    /// The Manga / Novels dropdown under the title is showing. Closes with the header pill.
    @State private var sectionOpen = false
    /// The title's frame in the window, where the dropdown hangs from.
    @State private var sectionAnchor: CGRect = .zero
    /// The local comic the Continue card opens.
    @State private var resumeID: UUID?
    @State private var pendingDeleteID: String?
    @State private var path = NavigationPath()
    /// What the screen shows, built from the store by `LibraryFeed`; nil until the first build lands. While a
    /// full-screen reader is open the feed is paused and this is kept, so the list keeps its items and scroll position.
    @State private var feed: LibraryFeedData?

    /// Legacy keys are read only when the combined state is missing, so a later edit is not overwritten by them.
    private var screen: LibraryScreenState {
        LibraryScreenState.decode(stateRaw) ?? LibraryScreenState.migrated(from: LibraryLegacyPreferences(
            sortRaw: sortRaw, unreadOnly: unreadOnly, sourceRaw: sourceRaw, isGrid: isGrid
        ))
    }

    private var filter: CategoryFilter { CategoryFilter.from(storageKey: filterRaw) }

    /// Three columns on iPhone; iPad keeps a flowing grid of about the same cover size.
    private var columns: [GridItem] {
        if sizeClass == .compact {
            return Array(repeating: GridItem(.flexible(), spacing: Theme.gridColumnGap), count: 3)
        }
        return [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: Theme.gridColumnGap)]
    }

    var body: some View {
        let state = screen
        let data = feed ?? LibraryFeedData()
        let pendingEntry = data.entries.first { $0.id == pendingDeleteID }
        let pending = pendingEntry?.comics ?? []
        NavigationStack(path: $path) {
            Group {
                if feed == nil {
                    // The first build has not landed yet; the empty-library message would flash here.
                    Color.clear
                } else if data.all.isEmpty {
                    emptyLibrary
                } else {
                    content(data, state: state)
                }
            }
            // The app's own field rather than `.searchable`: on iOS 26 the system one hides the title while it has focus,
            // so the field jumps up into the bar and back on Cancel, and it draws iOS's field where Browse uses the
            // themed one. This one stays put under the title, as Browse's does under its switcher.
            .topChrome { if feed != nil, !data.all.isEmpty { searchBar } }
            .themedPage()
            // With novels on, the title is the Manga / Novels switch in the leading toolbar slot, so the bar's own goes.
            .tabTitle(novelsOn ? "" : "Library")
            .toolbar { toolbar(state) }
            .navigationDestination(for: LibraryPage.self) { page in
                UpdatesView(segment: page == .history ? .history : .newChapters) { open($0) }
            }
            .navigationDestination(for: UUID.self) { id in
                if let comic = data.comicsByID[id] { ComicDetailView(comic: comic) }
            }
            .navigationDestination(for: LocalSeriesRoute.self) { LocalSeriesView(route: $0) }
            .navigationDestination(for: OPDSLocation.self) { OPDSFeedView(location: $0) }
            // The book rows of an OPDS catalog opened on this stack: from Updates, or from Global search on a series page.
            .navigationDestination(for: OPDSBook.self) { OPDSBookView(book: $0) }
            .komgaDestinations()
            .navigationDestination(for: ExternalSeriesRoute.self) { ExternalSeriesView(route: $0) }
            .navigationDestination(for: NovelPluginNovelRoute.self) { NovelPluginNovelView(route: $0) }
            .confirmationDialog(
                deleteTitle(pending),
                isPresented: Binding(
                    get: { pendingDeleteID != nil },
                    set: { if !$0 { pendingDeleteID = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button(deleteButton(pending), role: .destructive) { delete(pending) }
            } message: {
                Text(deleteMessage(pending, keepsSeries: pendingEntry?.saved != nil))
            }
            .modifier(ReaderCover(comicID: $resumeID))
            .sheet(isPresented: $showOptions) {
                LibraryOptionsSheet(state: state) { stateRaw = $0.json() }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .modifier(LibrarySheetChrome())
            }
            .dropDestination(for: URL.self) { urls, _ in
                let tokens = urls.filter(\.isFileURL).map(SecurityScope.init)
                guard !tokens.isEmpty else { return false }
                Task { await importer.importFiles(tokens, context: modelContext) }
                return true
            }
            .onAppear(perform: persistMigratedStateIfNeeded)
            // Leaving the tab or pushing a page puts the header back to the single ☰ button and the plain title.
            .onDisappear {
                menuOpen = false
                sectionOpen = false
            }
            .onChange(of: path.count) { _, _ in
                menuOpen = false
                sectionOpen = false
            }
        }
        .overlay {
            // Over the whole stack, so the card draws over the bar and a tap anywhere, the title included, closes it.
            if novelsOn {
                LibrarySectionDropdown(
                    isOpen: sectionOpen,
                    section: state.section,
                    counts: data.sideCounts,
                    anchor: sectionAnchor,
                    pick: { pickSection($0) },
                    close: { closeSection() }
                )
            }
        }
        .background {
            // Left out while a full-screen reader covers the Library: its queries would refetch, and this screen
            // rebuild, on every save made while reading. It comes back, and fetches once, when the reader closes.
            if !ReaderPresence.shared.isOpen {
                LibraryFeed(state: state, filter: filter, query: query, feed: $feed).equatable()
            }
        }
    }

    @ViewBuilder
    private func content(_ data: LibraryFeedData, state: LibraryScreenState) -> some View {
        let display = state.display
        // The pills are the user's categories; with none there is nothing to pick, so the row goes.
        let showPills = !data.categories.isEmpty
        let resume = data.resume
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if showPills {
                    // The 44pt tap targets add 6pt above the 32pt pills, so 14 here reads as 20 from what is above.
                    categoryPills(data.tabs, selected: data.filter).padding(.top, 14)
                }
                if let resume {
                    LibraryContinueCard(target: continueTarget(resume))
                        .padding(.horizontal, Theme.margin)
                        .padding(.top, showPills ? 24 : 20)
                }
                if let line = state.filters.summaryLine {
                    HStack(alignment: .firstTextBaseline) {
                        Text(line)
                            .font(.footnote)
                            .foregroundStyle(.primary.opacity(0.85))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Clear", action: clearFilters)
                            .font(.footnote.weight(.semibold))
                            .accessibilityLabel("Clear filters")
                            // 44pt tap target inside the 32pt row: the negative padding gives the height back.
                            .frame(minHeight: 44)
                            .padding(.vertical, -6)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, Theme.margin)
                    .padding(.top, 20)
                }
                if data.entries.isEmpty {
                    if let side = data.emptySide {
                        // Nothing on this side at all, so neither the filters nor the search are why it is empty.
                        emptySide(side).padding(.top, 32)
                    } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ContentUnavailableView.search(text: query)
                            .padding(.top, 32)
                    } else if state.filters.activeCount == 0 {
                        // Nothing is filtered or searched: the pill picked simply holds no series.
                        emptyPill(data).padding(.top, 32)
                    } else {
                        ContentUnavailableView {
                            Label("No series match", systemImage: "line.3.horizontal.decrease")
                        } description: {
                            Text("Filters apply to every series: on this iPhone, Komga, Kavita, OPDS and external.")
                        } actions: {
                            Button("Clear filters", action: clearFilters)
                        }
                        .padding(.top, 32)
                    }
                } else if display.grid {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.gridRowGap) {
                        ForEach(data.entries) { entry in seriesLink(entry) { gridCard(entry, display: display) } }
                    }
                    .padding(.horizontal, Theme.margin)
                    .padding(.top, showPills || resume != nil ? 28 : 20)
                    .padding(.bottom, 24)
                    .accessibilityIdentifier("library-grid")
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(data.entries) { entry in seriesLink(entry) { listRow(entry) } }
                    }
                    .padding(.top, showPills || resume != nil ? 20 : 8)
                    .padding(.bottom, 24)
                    .accessibilityIdentifier("library-list")
                }
            }
        }
        .modifier(LibraryPullRefresh(refresh: { await refresh() }, showUpdates: { openPage(.updates) }))
    }

    /// Pull to refresh: the watched folder is checked for new files and every server series for whether it is still
    /// there, then every Library series is asked for new chapters (`LibraryRefresh`). Returns the new chapters found.
    private func refresh() async -> Int? {
        let (watched, importer, context) = (watched, importer, modelContext)
        return await LibraryRefresh.run(container: modelContext.container) {
            await watched.check(importer: importer, context: context)
        }
    }

    /// The title with novels on: the side showing, large, with a chevron. Tapped, it drops `LibrarySectionDropdown`.
    /// Each side has its own grid, category counts, search results and Continue card.
    private func sectionTitle(_ state: LibraryScreenState) -> some View {
        LibrarySectionTitle(section: state.section, isOpen: sectionOpen, toggle: { toggleSection() }) { sectionAnchor = $0 }
    }

    /// The dropdown opens and closes with the header pill's spring; Reduce Motion fades it.
    private var sectionAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : LibraryHeaderMenu.grow
    }

    private func toggleSection() {
        if menuOpen { closeMenu() }
        withAnimation(sectionAnimation) { sectionOpen.toggle() }
    }

    private func closeSection() {
        withAnimation(sectionAnimation) { sectionOpen = false }
    }

    /// Shows the side picked; the grid swaps at once while the dropdown closes.
    private func pickSection(_ section: ContentType) {
        if section != screen.section {
            var next = screen
            next.section = section
            stateRaw = next.json()
        }
        closeSection()
    }

    /// The side showing has no series, while the other side does (an empty Library shows `emptyLibrary`).
    private func emptySide(_ side: ContentType) -> some View {
        ContentUnavailableView {
            Label(side == .novel ? "No novels yet" : "No manga yet", systemImage: side.librarySymbol)
        } description: {
            switch side {
            case .manga: Text("Import CBZ, ZIP, PDF or images from Files or iCloud Drive, or add a series from Browse.")
            case .novel: Text("Import EPUB files from Files or iCloud Drive, or add a novel from Browse.")
            }
        } actions: {
            Button("Import") { importer.requestPicker() }
                .accessibilityLabel(side == .novel ? "Import novels" : "Import manga")
        }
    }

    /// The pill picked holds no series, with nothing filtered or searched. All is the series in no category, so it is
    /// empty once every series is in one.
    private func emptyPill(_ data: LibraryFeedData) -> some View {
        let name = data.categories.first { CategoryFilter.category($0.id) == data.filter }?.name
        return ContentUnavailableView {
            if let name {
                Label("Nothing in \(name)", systemImage: "folder")
            } else {
                Label("Every series is in a category", systemImage: "folder")
            }
        } description: {
            if name != nil {
                Text("Pick this category when you add a series, or use Edit categories on a series' page.")
            } else {
                Text("All lists the series in no category. Pick a category above to see the rest.")
            }
        }
    }

    /// Quiet pills: the selected one on the raised surface, the rest plain grey. No counts; those live in the filter sheet.
    private func categoryPills(_ tabs: [LibraryTab], selected filter: CategoryFilter) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tabs) { tab in
                    let selected = tab.filter == filter
                    Button { filterRaw = tab.filter.storageKey } label: {
                        Text(tab.title)
                            .font(.system(size: 15, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Theme.label : Theme.secondary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: Theme.pillHeight)
                            .background(selected ? Theme.raised : .clear, in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, Theme.margin)
        }
    }

    /// The Continue card for what the feed picked: a comic opens the reader, a saved series its page.
    private func continueTarget(_ resume: LibraryResume) -> LibraryContinueTarget {
        LibraryContinueTarget(
            title: resume.title,
            detail: resume.detail,
            fraction: resume.fraction,
            cover: resume.cover,
            hint: resume.hint,
            open: {
                switch resume.action {
                case .reader(let id): resumeID = id
                case .series(let destination): open(destination)
                }
            }
        )
    }

    /// Pushes a series destination from somewhere other than a row, and from the rows of extension and plugin series.
    private func open(_ destination: LibraryDestination) {
        switch destination {
        case .comic(let id): path.append(id)
        case .local(let route): path.append(route)
        case .komga(let route): path.append(route)
        case .opds(let location): path.append(location)
        case .external(let route): path.append(route)
        case .novelPlugin(let route): path.append(route)
        case .savedSource: open(destination.resolved)
        case .blocked: break
        }
    }

    @ViewBuilder
    private func seriesLink<Label: View>(_ entry: LibraryEntry, @ViewBuilder label: () -> Label) -> some View {
        let linked = link(entry, label: label)
            .buttonStyle(.plain)
            .contextMenu { menu(entry) }
        linked
    }

    @ViewBuilder
    private func link<Label: View>(_ entry: LibraryEntry, @ViewBuilder label: () -> Label) -> some View {
        switch entry.destination {
        case .comic(let id):
            NavigationLink(value: id, label: label)
        case .local(let route):
            NavigationLink(value: route, label: label)
        case .komga(let route):
            NavigationLink(value: route, label: label)
        case .opds(let location):
            NavigationLink(value: location, label: label)
        case .external(let route):
            NavigationLink(value: route, label: label)
        case .novelPlugin(let route):
            NavigationLink(value: route, label: label)
        case .savedSource:
            // The route is decoded from the stored series here, on the tap, not for every card on every build.
            Button(action: { open(entry.destination) }, label: label)
        case .blocked:
            Button(action: {}, label: label)
        }
    }

    /// v4 card: the cover with its unread pill, then the title under it. The cover and title are the card. The pill is
    /// gold with the new chapters a refresh found since the series was last opened, else quiet with every unread one.
    @ViewBuilder
    private func gridCard(_ entry: LibraryEntry, display: LibraryDisplay) -> some View {
        let series = entry.series
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(Theme.gridCoverRatio, contentMode: .fit)
                .overlay { cover(entry, maxPixel: 720) }
                .overlay(alignment: .topLeading) {
                    if display.showUnreadBadge, series.unread > 0 {
                        let isNew = series.newChapters > 0
                        Text("\(isNew ? series.newChapters : series.unread)")
                            .font(.system(size: 12, weight: isNew ? .bold : .semibold))
                            .foregroundStyle(isNew ? Theme.onAccentFixed : .white)
                            .padding(.horizontal, 8)
                            .frame(minHeight: 22)
                            .background(isNew ? Theme.accentFixed : Theme.coverBadgeFill, in: Capsule())
                            .padding(6)
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if display.showDownloadBadge, series.downloaded > 0 {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(Theme.coverBadgeFill, in: Capsule())
                            .padding(6)
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if display.showSourceBadge {
                        Text(series.source.label)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Theme.coverBadgeFill, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .padding(6)
                            .accessibilityHidden(true)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
            Text(series.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.label)
                .multilineTextAlignment(.leading)
                .lineLimit(2, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(gridLabel(series, blocked: entry.blocked))
        .accessibilityHint(hint(entry))
    }

    @ViewBuilder
    private func listRow(_ entry: LibraryEntry) -> some View {
        let series = entry.series
        HStack(spacing: 12) {
            cover(entry, maxPixel: 240)
                .frame(width: 44, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: Theme.thumbRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(series.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(series.listStatus).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                Text(series.sourceDetail).font(.caption).foregroundStyle(Theme.tertiary).lineLimit(1)
                HStack(spacing: 8) {
                    Capsule()
                        .fill(Theme.raised)
                        .frame(height: 3)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(Theme.accent)
                                .scaleEffect(x: series.progressFraction, y: 1, anchor: .leading)
                        }
                    if series.total > 0 {
                        Text("\(series.finishedChapters)/\(series.total)")
                            .font(.caption2)
                            .foregroundStyle(Theme.secondary)
                            .fixedSize()
                    }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            listBadge(series)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 20)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(listLabel(series, blocked: entry.blocked))
        .accessibilityHint(hint(entry))
    }

    /// New chapters in a gold pill, as on the grid cover; else the unread count in a raised pill; a faint check once
    /// everything is read; nothing when the chapter count is unknown.
    @ViewBuilder
    private func listBadge(_ series: LibrarySeries) -> some View {
        if series.newChapters > 0 {
            Text("\(series.newChapters)")
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.onAccentFixed)
                .padding(.horizontal, 8)
                .frame(minWidth: 24, minHeight: 22)
                .background(Theme.accentFixed, in: Capsule())
                .accessibilityHidden(true)
        } else if series.unread > 0 {
            Text("\(series.unread)")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .frame(minWidth: 24, minHeight: 22)
                .background(Theme.raised, in: Capsule())
                .accessibilityHidden(true)
        } else if series.total > 0, series.started {
            Image(systemName: "checkmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color(.tertiaryLabel))
                .frame(minWidth: 24, minHeight: 22)
                .accessibilityHidden(true)
        }
    }

    private func cover(_ entry: LibraryEntry, maxPixel: CGFloat) -> some View {
        LibraryCoverView(cover: entry.cover, maxPixel: maxPixel)
    }

    private var emptyLibrary: some View {
        ContentUnavailableView {
            Label("Your library is empty", systemImage: "books.vertical")
        } description: {
            Text("Reader doesn’t come with any comics. Import CBZ, ZIP, or images you already have from Files or iCloud Drive. Everything stays on this device.")
        } actions: {
            Button("Import") { importer.requestPicker() }
                .accentButton()
                .controlSize(.large)
                .accessibilityLabel("Import comics")
        }
    }

    /// One ☰ button (UX 16). Open, it holds History, Updates, Search and Filter; the badge dot means unread new chapters.
    @ToolbarContentBuilder
    private func toolbar(_ state: LibraryScreenState) -> some ToolbarContent {
        // The pill draws its own glass; on iOS 26 the item's shared background would add a second, 206pt-wide one.
        // The title is plain large type, like the title it stands in for, so it goes without one too.
        if #available(iOS 26, *) {
            if novelsOn {
                ToolbarItem(placement: .topBarLeading) { sectionTitle(state) }.sharedBackgroundVisibility(.hidden)
            }
            ToolbarItem(placement: .topBarTrailing) { headerMenu(state) }.sharedBackgroundVisibility(.hidden)
        } else {
            if novelsOn {
                ToolbarItem(placement: .topBarLeading) { sectionTitle(state) }
            }
            ToolbarItem(placement: .topBarTrailing) { headerMenu(state) }
        }
    }

    private func headerMenu(_ state: LibraryScreenState) -> some View {
        LibraryHeaderMenu(
            isOpen: $menuOpen,
            hasNewChapters: feed?.hasUnreadUpdates ?? false,
            filterCount: state.filters.activeCount,
            canSearch: !(feed?.all.isEmpty ?? true),
            history: { openPage(.history) },
            updates: { openPage(.updates) },
            search: {
                closeMenu()
                openSearch()
            },
            filter: {
                closeMenu()
                presentOptions()
            }
        )
    }

    /// Browse's search field, pinned under the title so it shows wherever the grid is scrolled to. Cancel slides in
    /// beside it while it is in use; the title and the field themselves never move.
    private var searchBar: some View {
        let active = searchFocused || !query.isEmpty
        return HStack(spacing: 12) {
            ThemedSearchField(text: $query, prompt: "Search your library", focus: $searchFocused) { searchFocused = false }
            if active {
                Button("Cancel", action: endSearch)
                    .font(Theme.row)
                    .frame(minHeight: 44)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 8)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: active)
    }

    private func openSearch() {
        searchFocused = true
    }

    /// Clears the search and gives up the keyboard.
    private func endSearch() {
        searchFocused = false
        query = ""
    }

    /// Collapses the pill with the same spring it opened with.
    private func closeMenu() {
        withAnimation(reduceMotion ? nil : LibraryHeaderMenu.grow) { menuOpen = false }
    }

    private func openPage(_ page: LibraryPage) {
        menuOpen = false
        path.append(page)
    }

    @ViewBuilder
    private func menu(_ entry: LibraryEntry) -> some View {
        Button(entry.series.onHold ? "Remove on hold" : "On hold", systemImage: "pause.circle") {
            setOnHold(entry, on: !entry.series.onHold)
        }
        Button("Mark as unread", systemImage: "circle") { markUnread(entry) }
        Menu("Category", systemImage: "folder") {
            Button("None") { assign(entry, category: nil) }
            ForEach(feed?.categories ?? []) { category in
                Button(category.name) { assign(entry, category: category.record) }
            }
        }
        if entry.saved != nil, !entry.comics.isEmpty {
            Button("Downloaded chapters", systemImage: "arrow.down.circle") {
                openDownloaded(entry)
            }
        }
        if entry.saved != nil {
            Divider()
            Button("Remove from Library", systemImage: "bookmark.slash", role: .destructive) {
                entry.saved?.removeFromLibrary(modelContext)
            }
        }
        if !entry.comics.isEmpty {
            if entry.saved == nil { Divider() }
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDeleteID = entry.id }
        }
    }

    /// Opens the files already on this device, including when the card itself opens the server.
    private func openDownloaded(_ entry: LibraryEntry) {
        switch LibraryFeedBuilder.filesDestination(name: entry.series.title, files: entry.comics) {
        case .comic(let id): path.append(id)
        case .local(let route): path.append(route)
        default: break
        }
    }

    private func presentOptions() {
        if reduceMotion {
            showOptions = true
        } else {
            withAnimation(ReaderMotion.sheet(reduceMotion: false)) { showOptions = true }
        }
    }

    private func clearFilters() {
        var next = screen
        next.filters = .empty
        stateRaw = next.json()
        query = ""
        searchFocused = false
    }

    private func persistMigratedStateIfNeeded() {
        guard LibraryScreenState.decode(stateRaw) == nil else { return }
        stateRaw = screen.json()
    }

    private func setOnHold(_ entry: LibraryEntry, on: Bool) {
        let raw = on ? SeriesStatus.storedOnHold : ""
        entry.saved?.statusRaw = raw
        for comic in entry.comics { comic.seriesStatusRaw = raw }
        try? modelContext.save()
    }

    private func markUnread(_ entry: LibraryEntry) {
        for comic in entry.comics {
            comic.lastPage = 0
            comic.lastReadAt = nil
        }
        if let saved = entry.saved {
            saved.lastChapter = 0
            saved.lastReadAt = nil
            saved.lastPage = 0
            saved.clearExternalChapterLog()
        }
        try? modelContext.save()
    }

    private func assign(_ entry: LibraryEntry, category: CategoryRecord?) {
        for comic in entry.comics { comic.category = category }
        entry.saved?.categoryID = category?.id.uuidString
        try? modelContext.save()
    }

    private func deleteTitle(_ comics: [ComicRecord]) -> String {
        if comics.count == 1 { return "Delete from library?" }
        return "Delete \(comics.count) chapters?"
    }

    private func deleteButton(_ comics: [ComicRecord]) -> String {
        if comics.count == 1, let title = comics.first?.title { return "Delete “\(title)”" }
        return "Delete"
    }

    private func deleteMessage(_ comics: [ComicRecord], keepsSeries: Bool) -> String {
        let removed: String
        if comics.count == 1, let title = comics.first?.title {
            removed = "“\(title)” will be removed from this device."
        } else {
            removed = "These chapters will be removed from this device."
        }
        return keepsSeries ? removed + " The series stays in your library." : removed
    }

    private func delete(_ comics: [ComicRecord]) {
        for comic in comics {
            LibraryFiles.remove(id: comic.id)
            modelContext.delete(comic)
        }
        try? modelContext.save()
        pendingDeleteID = nil
    }

    private func gridLabel(_ series: LibrarySeries, blocked: String?) -> String {
        let progress: String
        if series.total <= 0 {
            progress = series.started ? "In progress" : "Not started"
        } else if let unread = series.badge?.unread {
            progress = "\(unread) unread of \(series.total) \(series.total == 1 ? "chapter" : "chapters")"
        } else {
            // No unread chapters left: say so, since the cover then carries no badge.
            progress = "Finished, \(series.total) \(series.total == 1 ? "chapter" : "chapters")"
        }
        return joined(series.title, newLabel(series), progress, series.onHold ? "On hold" : nil, blocked)
    }

    private func listLabel(_ series: LibrarySeries, blocked: String?) -> String {
        joined(series.title, newLabel(series), series.listStatus, series.onHold ? "On hold" : nil, series.sourceDetail, blocked)
    }

    /// "2 new chapters", read first, as the gold pill is what the card leads with.
    private func newLabel(_ series: LibrarySeries) -> String? {
        guard series.newChapters > 0 else { return nil }
        return "\(series.newChapters) new \(series.newChapters == 1 ? "chapter" : "chapters")"
    }

    private func joined(_ parts: String?...) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func hint(_ entry: LibraryEntry) -> String {
        switch entry.destination {
        case .blocked(let reason) where reason == "Source not installed":
            "Install the source to open this series"
        case .blocked:
            "Unavailable"
        case .local:
            "Opens chapters"
        default:
            "Opens details"
        }
    }
}

/// Everything the Library screen draws, built from the store by `LibraryFeed`. Equatable, so the screen redraws when
/// something it shows changes rather than on every save.
private struct LibraryFeedData: Equatable {
    var all: [LibrarySeries] = []
    var entries: [LibraryEntry] = []
    var tabs: [LibraryTab] = []
    /// The selected pill: the stored choice, or All when it is Default or a deleted category.
    var filter: CategoryFilter = .all
    var categories: [LibraryCategoryChoice] = []
    var resume: LibraryResume?
    /// The Manga or Novels side showing, when it has no series at all. Nil with novels off.
    var emptySide: ContentType?
    /// Series on each side of the Library, for the Manga / Novels dropdown.
    var sideCounts: [ContentType: Int] = [:]
    var hasUnreadUpdates = false
    /// Every comic, for the detail page pushed by id.
    var comicsByID: [UUID: ComicRecord] = [:]
}

/// A category as a pill or a menu item. The name is copied so drawing it reads no record.
private struct LibraryCategoryChoice: Equatable, Identifiable {
    var id: String
    var name: String
    var record: CategoryRecord
}

/// What the Continue card shows. The tap is a value rather than a closure, so the feed can compare it.
private struct LibraryResume: Equatable {
    enum Action: Equatable {
        case reader(UUID)
        case series(LibraryDestination)
    }

    var title: String
    var detail: String
    var fraction: Double?
    var cover: LibraryCover
    var hint: String
    var action: Action
}

/// The Library's queries, in a view that draws nothing. It builds `LibraryFeedData` from them and hands it to the
/// screen when it changes, so the screen's own body does no fetching or sorting. The screen leaves it out while a
/// full-screen reader is open.
private struct LibraryFeed: View, Equatable {
    let state: LibraryScreenState
    let filter: CategoryFilter
    let query: String
    @Binding var feed: LibraryFeedData?

    @Query(sort: \ComicRecord.addedAt, order: .reverse) private var comics: [ComicRecord]
    @Query(sort: \CategoryRecord.name) private var categories: [CategoryRecord]
    @Query(filter: #Predicate<SavedSeries> { $0.inLibrary }, sort: \SavedSeries.addedAt, order: .reverse) private var savedSeries: [SavedSeries]
    @Query(sort: \ServerRecord.createdAt) private var servers: [ServerRecord]
    @Query private var extensions: [InstalledExtensionRecord]
    @Query private var novelPlugins: [InstalledNovelPluginRecord]
    /// Only the newest update is needed (for the dot on Updates), so only it is fetched.
    @Query(LibraryFeed.newestUpdate) private var updates: [UpdateRecord]
    @AppStorage(ChapterAlerts.seenAtKey) private var updatesSeenAt = 0.0
    @AppStorage(Privacy.downloadedOnlyKey) private var downloadedOnly = false
    @AppStorage(Labs.novelsKey) private var novelsOn = false

    private static var newestUpdate: FetchDescriptor<UpdateRecord> {
        var descriptor = FetchDescriptor<UpdateRecord>(sortBy: [SortDescriptor(\.foundAt, order: .reverse)])
        descriptor.fetchLimit = 1
        return descriptor
    }

    /// The screen redraws for its own reasons (the header menu, sheets, navigation). Only these inputs change what
    /// the feed builds; the queries and settings above redraw it by themselves.
    nonisolated static func == (lhs: LibraryFeed, rhs: LibraryFeed) -> Bool {
        lhs.state == rhs.state && lhs.filter == rhs.filter && lhs.query == rhs.query
    }

    var body: some View {
        // Each query is read once per build and handed over as an array: reading one is a fetch.
        let built = LibraryFeedBuilder(
            comics: comics, categories: categories, savedSeries: savedSeries, servers: servers,
            extensions: extensions, novelPlugins: novelPlugins, downloadedOnly: downloadedOnly
        ).build(
            state: state,
            // With novels off there is no Manga / Novels switch, so the Library keeps both, as it did before the switch.
            type: novelsOn ? state.section : nil,
            filter: filter,
            query: query,
            hasUnreadUpdates: UpdateFeed.hasUnseen(
                newestFoundAt: updates.first?.foundAt,
                seenAt: updatesSeenAt > 0 ? Date(timeIntervalSince1970: updatesSeenAt) : nil
            )
        )
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: built, initial: true) { _, new in
                if feed != new { feed = new }
            }
    }
}

/// Builds what the Library shows from records already fetched. The servers, extensions and plugins are plain arrays
/// here; the screen used to read those queries again for every row.
@MainActor
private struct LibraryFeedBuilder {
    let comics: [ComicRecord]
    let categories: [CategoryRecord]
    let savedSeries: [SavedSeries]
    let servers: [ServerRecord]
    let extensions: [InstalledExtensionRecord]
    let novelPlugins: [InstalledNovelPluginRecord]
    let downloadedOnly: Bool

    /// `type` is the Manga or Novels side showing; nil shows both.
    func build(
        state: LibraryScreenState, type: ContentType?, filter: CategoryFilter, query: String, hasUnreadUpdates: Bool
    ) -> LibraryFeedData {
        let known = Set(categories.map { $0.id.uuidString })
        let resolved = Self.resolved(filter, known: known)
        let chapters = comics.map { comic in
            LibraryChapterInput(
                id: comic.id.uuidString,
                title: comic.title,
                seriesName: comic.seriesName,
                addedAt: comic.addedAt,
                lastReadAt: comic.lastReadAt,
                categoryID: comic.category?.id.uuidString,
                // Manga keeps the exact last-page rule; the percentage rounds up and would finish a long file one page early.
                finished: comic.isNovel ? comic.progress == .finished : comic.lastReadAt != nil && comic.libraryItem().pagesLeft == 0,
                onHold: comic.seriesStatusRaw == SeriesStatus.storedOnHold,
                contentType: comic.contentType
            )
        }
        let savedInputs = savedSeries.map { series in
            LibrarySavedInput(
                id: stableID(series),
                title: series.title,
                alternativeTitles: series.alternativeTitles,
                addedAt: series.addedAt,
                lastReadAt: series.lastReadAt,
                categoryID: series.categoryID.flatMap { known.contains($0) ? $0 : nil },
                source: sourceKind(series),
                lastChapter: series.lastChapter,
                chapterCount: series.chapterCount,
                onHold: series.statusRaw == SeriesStatus.storedOnHold,
                contentType: series.contentType,
                // An extension series keeps each chapter's state, so only the chapters read count, not every one before
                // the chapter read last.
                readChapters: series.isExternal && series.contentType == .manga ? series.readChapterIDs.count : nil,
                newChaptersBaseline: series.newChaptersBaseline
            )
        }
        let all = LibraryCatalog.series(chapters: chapters, saved: savedInputs)
        let shown = LibraryCatalog.sorted(
            LibraryCatalog.filtered(all, type: type, category: Self.listed(resolved), filters: state.filters, query: query),
            by: state.ordering
        )
        // Default (uncategorised) is not a pill in v4: All lists those series. The pills carry no counts, so the All
        // tab keeps the count of every series.
        let tabs = LibraryCatalog.tabs(
            series: all,
            type: type,
            categories: categories.map { ($0.id.uuidString, $0.name) },
            filters: state.filters,
            query: query,
            includesDefault: false
        )
        let comicsByID = Dictionary(comics.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        let savedByID = Dictionary(savedSeries.map { (stableID($0), $0) }, uniquingKeysWith: { first, _ in first })
        return LibraryFeedData(
            all: all,
            entries: shown.map { entry(for: $0, comicsByID: comicsByID, savedByID: savedByID) },
            tabs: tabs,
            filter: resolved,
            categories: categories.map { LibraryCategoryChoice(id: $0.id.uuidString, name: $0.name, record: $0) },
            resume: resume(type: type, all: all, comicsByID: comicsByID, savedByID: savedByID),
            emptySide: type.flatMap { side in all.contains { $0.contentType == side } ? nil : side },
            sideCounts: all.reduce(into: [ContentType: Int]()) { counts, series in counts[series.contentType, default: 0] += 1 },
            hasUnreadUpdates: hasUnreadUpdates,
            comicsByID: Dictionary(comics.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        )
    }

    /// The pills are All plus the user's categories; a stored Default or deleted-category choice falls back to All.
    private static func resolved(_ filter: CategoryFilter, known: Set<String>) -> CategoryFilter {
        switch filter {
        case .uncategorized:
            return .all
        case .category(let id) where !known.contains(id):
            return .all
        default:
            return filter
        }
    }

    /// What the pill picked lists. All is the series in no category: one put in a category shows under its own pill
    /// only, not under All as well. With no categories every series is in none, so All still lists the whole Library.
    private static func listed(_ pill: CategoryFilter) -> CategoryFilter {
        pill == .all ? .uncategorized : pill
    }

    /// The most recently read series that is not finished: a local file, or a saved series opened at its page.
    /// A saved series follows the grid's rules: Downloaded only and a missing server fall back to the files on this device.
    /// With a side picked, only manga or only novels are considered.
    private func resume(
        type: ContentType?,
        all: [LibrarySeries],
        comicsByID: [String: ComicRecord],
        savedByID: [String: SavedSeries]
    ) -> LibraryResume? {
        let savedPrefix = "saved:"
        var candidates = comics.filter { type == nil || $0.contentType == type }.map { comic in
            ContinueCandidate(
                id: comic.id.uuidString, lastReadAt: comic.lastReadAt, finished: comic.progress == .finished,
                hiddenAt: comic.hiddenFromHistoryAt
            )
        }
        candidates += savedSeries.filter { type == nil || $0.contentType == type }.map { series in
            ContinueCandidate(
                id: savedPrefix + stableID(series), lastReadAt: series.lastReadAt,
                // The series record only knows the last chapter opened; reaching the last one counts as finished.
                finished: series.chapterCount > 0 && series.lastChapter >= series.chapterCount,
                hiddenAt: series.hiddenFromHistoryAt
            )
        }
        guard let pick = LibraryContinue.pick(candidates) else { return nil }
        if let comic = comicsByID[pick.id] {
            let left = LibraryContinue.pagesLeftText(comic.libraryItem().pagesLeft)
                ?? SeriesDetailCopy.pageText(page: comic.lastPage + 1, of: comic.pageCount)
            let chapter = comic.seriesName.flatMap { $0.isEmpty ? nil : comic.title }
            return LibraryResume(
                title: comic.seriesName.flatMap { $0.isEmpty ? nil : $0 } ?? comic.title,
                detail: [chapter, left].compactMap { $0 }.joined(separator: " · "),
                fraction: comic.progress.fraction,
                cover: seriesCover(for: comic, all: all, comicsByID: comicsByID, savedByID: savedByID),
                hint: "Opens the reader at the saved page",
                action: .reader(comic.id)
            )
        }
        guard pick.id.hasPrefix(savedPrefix),
              let series = savedByID[String(pick.id.dropFirst(savedPrefix.count))],
              let library = all.first(where: { $0.origin == .saved(stableID(series)) }) else { return nil }
        let files = library.chapterIDs.compactMap { comicsByID[$0] }
        let target = destination(library, files: files, saved: series)
        // A card that could not open anything would be a dead button.
        if case .blocked = target { return nil }
        return LibraryResume(
            title: series.title,
            detail: [series.lastChapterTitle, "Page \(series.lastPage + 1)"].compactMap { $0 }.joined(separator: " · "),
            fraction: series.chapterCount > 0 ? Double(series.lastChapter) / Double(series.chapterCount) : nil,
            cover: cover(saved: series, file: library.coverChapterID.flatMap { comicsByID[$0] } ?? files.first),
            hint: "Opens the series",
            action: .series(target)
        )
    }

    /// The cover the Library grid shows for the series a file belongs to, so the Continue card
    /// shows the series cover rather than the first page of the chapter being read.
    private func seriesCover(
        for comic: ComicRecord,
        all: [LibrarySeries],
        comicsByID: [String: ComicRecord],
        savedByID: [String: SavedSeries]
    ) -> LibraryCover {
        let id = comic.id.uuidString
        guard let series = all.first(where: { $0.chapterIDs.contains(id) }) else {
            return .file(comic.id, comic.coverFileName)
        }
        return entry(for: series, comicsByID: comicsByID, savedByID: savedByID).cover
    }

    private func entry(
        for series: LibrarySeries,
        comicsByID: [String: ComicRecord],
        savedByID: [String: SavedSeries]
    ) -> LibraryEntry {
        let files = series.chapterIDs.compactMap { comicsByID[$0] }
        let saved: SavedSeries? = {
            if case .saved(let id) = series.origin { return savedByID[id] }
            return nil
        }()
        let coverComic = series.coverChapterID.flatMap { comicsByID[$0] } ?? files.first
        return LibraryEntry(
            series: series,
            comics: files,
            saved: saved,
            destination: destination(series, files: files, saved: saved),
            cover: cover(saved: saved, file: coverComic)
        )
    }

    private func destination(_ series: LibrarySeries, files: [ComicRecord], saved: SavedSeries?) -> LibraryDestination {
        switch series.origin {
        case .comic(let id):
            guard let uuid = UUID(uuidString: id) else { return .blocked("Missing comic") }
            return .comic(uuid)
        case .local(let name):
            return Self.filesDestination(name: name, files: files)
        case .saved:
            guard let saved else {
                return files.isEmpty ? .blocked("Missing series") : Self.filesDestination(name: series.title, files: files)
            }
            let remote = destination(saved)
            // Downloaded only, a missing server, or an uninstalled source: the files on this device are the series.
            if !files.isEmpty, downloadedOnly || isBlocked(remote) {
                return Self.filesDestination(name: series.title, files: files)
            }
            return remote
        }
    }

    static func filesDestination(name: String, files: [ComicRecord]) -> LibraryDestination {
        if files.count == 1, let only = files.first { return .comic(only.id) }
        return .local(LocalSeriesRoute(name: name, chapterIDs: files.map(\.id)))
    }

    private func isBlocked(_ destination: LibraryDestination) -> Bool {
        if case .blocked = destination { return true }
        return false
    }

    private func destination(_ saved: SavedSeries) -> LibraryDestination {
        .of(saved, servers: servers, extensions: extensions, novelPlugins: novelPlugins, deferred: true)
    }

    private func cover(saved: SavedSeries?, file: ComicRecord?) -> LibraryCover {
        LibraryCover.of(
            saved: saved, file: file, downloadedOnly: downloadedOnly, servers: servers, extensions: extensions, novelPlugins: novelPlugins
        )
    }

    private func sourceKind(_ series: SavedSeries) -> LibrarySourceKind {
        if series.isExternal { return .external }
        return switch servers.first(where: { $0.id == series.serverID })?.kind {
        case .komga: .komga
        case .kavita: .kavita
        case .opds, .none: .opds
        }
    }

    private func stableID(_ series: SavedSeries) -> String {
        if let key = series.externalKey { return key }
        return "\(series.serverID?.uuidString ?? "none")|\(series.seriesID)"
    }
}

private struct LibraryEntry: Identifiable, Equatable {
    var series: LibrarySeries
    var comics: [ComicRecord]
    var saved: SavedSeries?
    var destination: LibraryDestination
    var cover: LibraryCover

    var id: String { series.id }
    var blocked: String? {
        if case .blocked(let reason) = destination { return reason }
        return nil
    }
}

/// Where a Library card or a History cover leads.
enum LibraryDestination: Equatable {
    case comic(UUID)
    case local(LocalSeriesRoute)
    case komga(KomgaBooksRoute)
    case opds(OPDSLocation)
    case external(ExternalSeriesRoute)
    case novelPlugin(NovelPluginNovelRoute)
    /// An extension or plugin series whose source is installed; `resolved` decodes its route from the stored series.
    case savedSource(SavedSeries)
    case blocked(String)

    /// A saved or streamed series' page on the server or source it came from. `resumes` asks the page to open its
    /// Continue chapter once it has loaded. `deferred` leaves an extension or plugin series' route undecoded
    /// (`savedSource`) for a screen that builds every series at once, such as the Library on each keystroke.
    static func of(
        _ saved: SavedSeries, servers: [ServerRecord], extensions: [InstalledExtensionRecord],
        novelPlugins: [InstalledNovelPluginRecord], resumes: Bool = false, deferred: Bool = false
    ) -> LibraryDestination {
        if let pluginID = NovelPlugins.pluginID(fromPackage: saved.externalPkg) {
            let installed = novelPlugins.contains { $0.pluginID == pluginID && $0.hasFile }
            guard installed else { return .blocked("Source not installed") }
            if deferred { return .savedSource(saved) }
            guard var route = saved.novelPluginRoute else { return .blocked("Source not installed") }
            route.resumes = resumes
            return .novelPlugin(route)
        }
        if saved.isExternal {
            let installed = extensions.contains { $0.pkg == saved.externalPkg && $0.hasFile }
            guard installed, saved.externalSeries != nil else { return .blocked("Source not installed") }
            if deferred { return .savedSource(saved) }
            guard var route = saved.externalRoute else { return .blocked("Source not installed") }
            route.resumes = resumes
            return .external(route)
        }
        guard let server = servers.first(where: { $0.id == saved.serverID }), let url = URL(string: server.urlString) else {
            return .blocked("Server unavailable")
        }
        switch server.kind {
        case .komga:
            return .komga(KomgaBooksRoute(
                server: KomgaServer(source: server.source, api: KomgaAPI(base: url), title: server.name),
                series: KomgaSeries(id: saved.seriesID, name: saved.title, booksCount: saved.chapterCount),
                resumes: resumes
            ))
        case .opds, .kavita:
            guard let feed = server.resolved(saved.seriesID) else { return .blocked("Server unavailable") }
            return .opds(OPDSLocation(source: server.source, url: feed, title: saved.title, resumes: resumes))
        }
    }

    var isBlocked: Bool {
        if case .blocked = self { return true }
        return false
    }

    /// What a `savedSource` card opens; any other destination as it is.
    var resolved: LibraryDestination {
        guard case .savedSource(let saved) = self else { return self }
        if let route = saved.novelPluginRoute { return .novelPlugin(route) }
        if let route = saved.externalRoute { return .external(route) }
        return .blocked("Source not installed")
    }
}

struct ReaderCover: ViewModifier {
    @Binding var comicID: UUID?
    @Environment(\.modelContext) private var modelContext

    /// The one record, fetched by id. A query of every comic here would be refetched on each save behind the reader.
    private func comic(_ id: UUID) -> ComicRecord? {
        var descriptor = FetchDescriptor<ComicRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    func body(content: Content) -> some View {
        content.fullScreenCover(
            isPresented: Binding(
                get: { comicID != nil },
                set: { if !$0 { comicID = nil } }
            )
        ) {
            if let comicID, let comic = comic(comicID) {
                LibraryReaderView(comic: comic)
            } else {
                ContentUnavailableView("Comic not found", systemImage: "book.closed")
            }
        }
    }
}

struct LocalSeriesView: View {
    let route: LocalSeriesRoute
    @Query(sort: \ComicRecord.addedAt, order: .reverse) private var comics: [ComicRecord]

    private var chapters: [ComicRecord] {
        let ids = Set(route.chapterIDs)
        let matched = ids.isEmpty
            ? comics.filter { ($0.seriesName ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == route.name }
            : comics.filter { ids.contains($0.id) }
        return naturalSort(matched, by: \.title)
    }

    var body: some View {
        List(chapters) { comic in
            NavigationLink(value: comic.id) {
                HStack(spacing: 12) {
                    FileImage(url: LibraryFiles.pageURL(id: comic.id, file: comic.coverFileName), maxPixel: 240)
                        .frame(width: 48, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.thumbRadius, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(comic.title).font(.body.weight(.semibold)).lineLimit(2)
                        Text(comic.progress.label)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .listRowBackground(Theme.groupedRow)
        }
        .themedList()
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
