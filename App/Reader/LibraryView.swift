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
    @Query(sort: \ComicRecord.addedAt, order: .reverse) private var comics: [ComicRecord]
    @Query(sort: \CategoryRecord.name) private var categories: [CategoryRecord]
    @Query(filter: #Predicate<SavedSeries> { $0.inLibrary }, sort: \SavedSeries.addedAt, order: .reverse) private var savedSeries: [SavedSeries]
    @Query(sort: \ServerRecord.createdAt) private var servers: [ServerRecord]
    @Query private var extensions: [InstalledExtensionRecord]
    @Query private var novelPlugins: [InstalledNovelPluginRecord]
    /// Only the newest update is needed (for the dot on Updates), so only it is fetched.
    @Query(LibraryView.newestUpdate) private var updates: [UpdateRecord]

    private static var newestUpdate: FetchDescriptor<UpdateRecord> {
        var descriptor = FetchDescriptor<UpdateRecord>(sortBy: [SortDescriptor(\.foundAt, order: .reverse)])
        descriptor.fetchLimit = 1
        return descriptor
    }
    @AppStorage(ChapterAlerts.seenAtKey) private var updatesSeenAt = 0.0
    @AppStorage(Privacy.downloadedOnlyKey) private var downloadedOnly = false

    @AppStorage("librarySort") private var sortRaw = LibrarySort.dateAdded.rawValue
    @AppStorage("categoryFilter") private var filterRaw = CategoryFilter.all.storageKey
    @AppStorage("libraryGrid") private var isGrid = true
    @AppStorage("libraryUnreadOnly") private var unreadOnly = false
    @AppStorage("librarySource") private var sourceRaw = ""
    @AppStorage(LibraryScreenState.storageKey) private var stateRaw = ""

    @State private var query = ""
    @State private var searching = false
    @State private var showOptions = false
    /// The header pill is expanded. Closes on navigation and when the tab goes away (UX 16).
    @State private var menuOpen = false
    /// The local comic the Continue card opens.
    @State private var resumeID: UUID?
    @State private var pendingDeleteID: String?
    @State private var path = NavigationPath()

    /// Legacy keys are read only when the combined state is missing, so a later edit is not overwritten by them.
    private var screen: LibraryScreenState {
        LibraryScreenState.decode(stateRaw) ?? LibraryScreenState.migrated(from: LibraryLegacyPreferences(
            sortRaw: sortRaw, unreadOnly: unreadOnly, sourceRaw: sourceRaw, isGrid: isGrid
        ))
    }

    private var filter: CategoryFilter { CategoryFilter.from(storageKey: filterRaw) }

    /// The pills are All plus the user's categories; a stored Default or deleted-category choice falls back to All.
    private var resolvedFilter: CategoryFilter {
        switch filter {
        case .uncategorized:
            return .all
        case .category(let id) where !categories.contains(where: { $0.id.uuidString == id }):
            return .all
        default:
            return filter
        }
    }

    /// Three columns on iPhone; iPad keeps a flowing grid of about the same cover size.
    private var columns: [GridItem] {
        if sizeClass == .compact {
            return Array(repeating: GridItem(.flexible(), spacing: Theme.gridColumnGap), count: 3)
        }
        return [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: Theme.gridColumnGap)]
    }

    private var hasUnreadUpdates: Bool {
        UpdateFeed.hasUnseen(
            newestFoundAt: updates.first?.foundAt,
            seenAt: updatesSeenAt > 0 ? Date(timeIntervalSince1970: updatesSeenAt) : nil
        )
    }

    var body: some View {
        let state = screen
        let snapshot = snapshot(state)
        let pendingEntry = snapshot.entries.first { $0.id == pendingDeleteID }
        let pending = pendingEntry?.comics ?? []
        NavigationStack(path: $path) {
            Group {
                if snapshot.all.isEmpty {
                    emptyLibrary
                } else {
                    content(snapshot, state: state)
                }
            }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $query, isPresented: $searching, prompt: "Search your library")
            .toolbar { toolbar(state) }
            .navigationDestination(for: LibraryPage.self) { page in
                UpdatesView(segment: page == .history ? .history : .newChapters) { open($0) }
            }
            .navigationDestination(for: UUID.self) { id in
                if let comic = comics.first(where: { $0.id == id }) { ComicDetailView(comic: comic) }
            }
            .navigationDestination(for: LocalSeriesRoute.self) { LocalSeriesView(route: $0) }
            .navigationDestination(for: OPDSLocation.self) { OPDSFeedView(location: $0) }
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
            // Leaving the tab or pushing a page puts the header back to the single ☰ button.
            .onDisappear { menuOpen = false }
            .onChange(of: path.count) { _, _ in menuOpen = false }
        }
    }

    private func snapshot(_ state: LibraryScreenState) -> LibrarySnapshot {
        let known = Set(categories.map { $0.id.uuidString })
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
                contentType: series.contentType
            )
        }
        let all = LibraryCatalog.series(chapters: chapters, saved: savedInputs)
        let shown = LibraryCatalog.sorted(
            LibraryCatalog.filtered(all, category: resolvedFilter, filters: state.filters, query: query),
            by: state.ordering
        )
        // Default (uncategorised) is not a pill in v4; those series are under All.
        let tabs = LibraryCatalog.tabs(
            series: all,
            categories: categories.map { ($0.id.uuidString, $0.name) },
            filters: state.filters,
            query: query
        ).filter { $0.filter != .uncategorized }
        let comicsByID = Dictionary(comics.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        let savedByID = Dictionary(savedSeries.map { (stableID($0), $0) }, uniquingKeysWith: { first, _ in first })
        let entries = shown.map { entry(for: $0, comicsByID: comicsByID, savedByID: savedByID) }
        return LibrarySnapshot(all: all, entries: entries, tabs: tabs)
    }

    @ViewBuilder
    private func content(_ snapshot: LibrarySnapshot, state: LibraryScreenState) -> some View {
        let display = state.display
        // The pills are the user's categories; with none there is nothing to pick, so the row goes.
        let showPills = !categories.isEmpty
        let resume = continueTarget(snapshot)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if showPills {
                    // The 44pt tap targets add 6pt above the 32pt pills, so 14 here reads as 20 from the title.
                    categoryPills(snapshot.tabs).padding(.top, 14)
                }
                if let resume {
                    LibraryContinueCard(target: resume)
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
                if snapshot.entries.isEmpty {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ContentUnavailableView {
                            Label("No series match", systemImage: "line.3.horizontal.decrease")
                        } description: {
                            Text("Filters apply to every series: on this iPhone, Komga, Kavita, OPDS and external.")
                        } actions: {
                            Button("Clear filters", action: clearFilters)
                        }
                        .padding(.top, 32)
                    } else {
                        ContentUnavailableView.search(text: query)
                            .padding(.top, 32)
                    }
                } else if display.grid {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.gridRowGap) {
                        ForEach(snapshot.entries) { entry in seriesLink(entry) { gridCard(entry, display: display) } }
                    }
                    .padding(.horizontal, Theme.margin)
                    .padding(.top, showPills || resume != nil ? 28 : 20)
                    .padding(.bottom, 24)
                    .accessibilityIdentifier("library-grid")
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(snapshot.entries) { entry in seriesLink(entry) { listRow(entry) } }
                    }
                    .padding(.top, showPills || resume != nil ? 20 : 8)
                    .padding(.bottom, 24)
                    .accessibilityIdentifier("library-list")
                }
            }
        }
    }

    /// Quiet pills: the selected one on the raised surface, the rest plain grey. No counts; those live in the filter sheet.
    private func categoryPills(_ tabs: [LibraryTab]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tabs) { tab in
                    let selected = tab.filter == resolvedFilter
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

    /// The most recently read series that is not finished: a local file, or a saved series opened at its page.
    /// A saved series follows the grid's rules: Downloaded only and a missing server fall back to the files on this device.
    private func continueTarget(_ snapshot: LibrarySnapshot) -> LibraryContinueTarget? {
        let comicsByID = Dictionary(comics.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        let savedByID = Dictionary(savedSeries.map { ("saved:" + stableID($0), $0) }, uniquingKeysWith: { first, _ in first })
        var candidates = comics.map { comic in
            ContinueCandidate(
                id: comic.id.uuidString, lastReadAt: comic.lastReadAt, finished: comic.progress == .finished,
                hiddenAt: comic.hiddenFromHistoryAt
            )
        }
        candidates += savedSeries.map { series in
            ContinueCandidate(
                id: "saved:" + stableID(series), lastReadAt: series.lastReadAt,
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
            return LibraryContinueTarget(
                title: comic.seriesName.flatMap { $0.isEmpty ? nil : $0 } ?? comic.title,
                detail: [chapter, left].compactMap { $0 }.joined(separator: " · "),
                fraction: comic.progress.fraction,
                cover: seriesCover(for: comic, snapshot: snapshot, comicsByID: comicsByID),
                hint: "Opens the reader at the saved page",
                open: { resumeID = comic.id }
            )
        }
        guard let series = savedByID[pick.id],
              let library = snapshot.all.first(where: { $0.origin == .saved(stableID(series)) }) else { return nil }
        let files = library.chapterIDs.compactMap { comicsByID[$0] }
        let target = destination(library, files: files, saved: series)
        // A card that could not open anything would be a dead button.
        if case .blocked = target { return nil }
        return LibraryContinueTarget(
            title: series.title,
            detail: [series.lastChapterTitle, "Page \(series.lastPage + 1)"].compactMap { $0 }.joined(separator: " · "),
            fraction: series.chapterCount > 0 ? Double(series.lastChapter) / Double(series.chapterCount) : nil,
            cover: cover(saved: series, file: library.coverChapterID.flatMap { comicsByID[$0] } ?? files.first),
            hint: "Opens the series",
            open: { open(target) }
        )
    }

    /// The cover the Library grid shows for the series a file belongs to, so the Continue card
    /// shows the series cover rather than the first page of the chapter being read.
    private func seriesCover(
        for comic: ComicRecord,
        snapshot: LibrarySnapshot,
        comicsByID: [String: ComicRecord]
    ) -> LibraryCover {
        let id = comic.id.uuidString
        guard let series = snapshot.all.first(where: { $0.chapterIDs.contains(id) }) else {
            return .file(comic.id, comic.coverFileName)
        }
        // Keyed like `snapshot(_:)`: `entry(for:)` looks saved series up by their bare stable ID.
        let savedByID = Dictionary(savedSeries.map { (stableID($0), $0) }, uniquingKeysWith: { first, _ in first })
        return entry(for: series, comicsByID: comicsByID, savedByID: savedByID).cover
    }

    /// Pushes a series destination from somewhere other than a row.
    private func open(_ destination: LibraryDestination) {
        switch destination {
        case .comic(let id): path.append(id)
        case .local(let route): path.append(route)
        case .komga(let route): path.append(route)
        case .opds(let location): path.append(location)
        case .external(let route): path.append(route)
        case .novelPlugin(let route): path.append(route)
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
        case .blocked:
            Button(action: {}, label: label)
        }
    }

    /// v4 card: the cover with a quiet unread pill, then the title under it. The cover and title are the card.
    @ViewBuilder
    private func gridCard(_ entry: LibraryEntry, display: LibraryDisplay) -> some View {
        let series = entry.series
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(Theme.gridCoverRatio, contentMode: .fit)
                .overlay { cover(entry, maxPixel: 720) }
                .overlay(alignment: .topLeading) {
                    if display.showUnreadBadge, series.unread > 0 {
                        Text("\(series.unread)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(minHeight: 22)
                            .background(Theme.coverBadgeFill, in: Capsule())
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

    /// Unread count in a raised pill; a faint check once everything is read; nothing when the chapter count is unknown.
    @ViewBuilder
    private func listBadge(_ series: LibrarySeries) -> some View {
        if series.unread > 0 {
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
        if #available(iOS 26, *) {
            ToolbarItem(placement: .topBarTrailing) { headerMenu(state) }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarTrailing) { headerMenu(state) }
        }
    }

    private func headerMenu(_ state: LibraryScreenState) -> some View {
        LibraryHeaderMenu(
            isOpen: $menuOpen,
            hasNewChapters: hasUnreadUpdates,
            filterCount: state.filters.activeCount,
            history: { openPage(.history) },
            updates: { openPage(.updates) },
            search: {
                closeMenu()
                searching = true
            },
            filter: {
                closeMenu()
                presentOptions()
            }
        )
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
            ForEach(categories) { category in
                Button(category.name) { assign(entry, category: category) }
            }
        }
        if entry.saved != nil, !entry.comics.isEmpty {
            Button("Downloaded chapters", systemImage: "arrow.down.circle") {
                openDownloaded(entry)
            }
        }
        if entry.saved != nil {
            Divider()
            Button("Remove from Library", systemImage: "heart.slash", role: .destructive) {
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
        switch filesDestination(name: entry.series.title, files: entry.comics) {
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
        searching = false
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
            return filesDestination(name: name, files: files)
        case .saved:
            guard let saved else {
                return files.isEmpty ? .blocked("Missing series") : filesDestination(name: series.title, files: files)
            }
            let remote = destination(saved)
            // Downloaded only, a missing server, or an uninstalled source: the files on this device are the series.
            if !files.isEmpty, downloadedOnly || isBlocked(remote) {
                return filesDestination(name: series.title, files: files)
            }
            return remote
        }
    }

    private func filesDestination(name: String, files: [ComicRecord]) -> LibraryDestination {
        if files.count == 1, let only = files.first { return .comic(only.id) }
        return .local(LocalSeriesRoute(name: name, chapterIDs: files.map(\.id)))
    }

    private func isBlocked(_ destination: LibraryDestination) -> Bool {
        if case .blocked = destination { return true }
        return false
    }

    private func destination(_ saved: SavedSeries) -> LibraryDestination {
        .of(saved, servers: servers, extensions: extensions, novelPlugins: novelPlugins)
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
        return joined(series.title, progress, series.onHold ? "On hold" : nil, blocked)
    }

    private func listLabel(_ series: LibrarySeries, blocked: String?) -> String {
        joined(series.title, series.listStatus, series.onHold ? "On hold" : nil, series.sourceDetail, blocked)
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

private struct LibrarySnapshot {
    var all: [LibrarySeries]
    var entries: [LibraryEntry]
    var tabs: [LibraryTab]
}

private struct LibraryEntry: Identifiable {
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
enum LibraryDestination {
    case comic(UUID)
    case local(LocalSeriesRoute)
    case komga(KomgaBooksRoute)
    case opds(OPDSLocation)
    case external(ExternalSeriesRoute)
    case novelPlugin(NovelPluginNovelRoute)
    case blocked(String)

    /// A saved or streamed series' page on the server or source it came from. `resumes` asks the page to open its
    /// Continue chapter once it has loaded.
    static func of(
        _ saved: SavedSeries, servers: [ServerRecord], extensions: [InstalledExtensionRecord],
        novelPlugins: [InstalledNovelPluginRecord], resumes: Bool = false
    ) -> LibraryDestination {
        if let pluginID = NovelPlugins.pluginID(fromPackage: saved.externalPkg) {
            let installed = novelPlugins.contains { $0.pluginID == pluginID && $0.hasFile }
            guard installed, var route = saved.novelPluginRoute else { return .blocked("Source not installed") }
            route.resumes = resumes
            return .novelPlugin(route)
        }
        if saved.isExternal {
            let installed = extensions.contains { $0.pkg == saved.externalPkg && $0.hasFile }
            guard installed, var route = saved.externalRoute else { return .blocked("Source not installed") }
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
        }
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
