import ReaderCore
import SwiftData
import SwiftUI

/// One chapter row on the shared series page. The row draws itself from these fields, so every source gets the same quiet row:
/// title, an optional date line, the page in progress in accent, a dot for a chapter that is new, and the download control on the right.
/// The other actions live on swipe and long-press.
struct SeriesChapterItem: Identifiable {
    var id: String
    var title: String
    /// Date or scanlator under the title; nil leaves the row to its title and progress.
    var subtitle: String?
    var read: SeriesReadState
    /// "Page 14 of 22" for the chapter in progress, drawn in accent after the subtitle.
    var progress: String?
    /// A chapter the Updates check found and the reader has not opened yet.
    var isNew = false
    var download: SeriesChapterDownload = .unavailable
    var enabled = true
    /// A spinner while the source fetches the chapter's pages.
    var opening = false
    var open: () -> Void
    /// Nil when the source cannot store read state for this chapter.
    var markRead: (() -> Void)?
    /// Nil when there is nothing before this chapter to mark, or the source cannot.
    var markPreviousRead: (() -> Void)?
}

/// Whether a chapter can be downloaded, is downloading, or is already on the device.
enum SeriesChapterDownload {
    case unavailable
    case ready(() -> Void)
    case busy
    /// `open` shows the downloaded copy; nil while the file is still being imported.
    case done(open: (() -> Void)?)

    var isDownloaded: Bool {
        if case .done = self { return true }
        return false
    }

    var isOffered: Bool {
        if case .unavailable = self { return false }
        return true
    }
}

struct SeriesSortControl {
    var newestFirst: Bool
    var set: (Bool) -> Void
}

struct SeriesResumeControl {
    var title: String
    var accessibilityLabel: String
    var identifier: String?
    var busy: Bool = false
    var action: () -> Void
}

struct SeriesLibraryControl {
    var inLibrary: Bool
    var hint: String
    var haptics: Bool
    var action: () -> Void
    /// Nil when the source has no long-press. Otherwise the same add or remove as the tap.
    var longPress: (() -> Void)?
    /// What a tap does while the series is in the Library, when that differs from `action`. Nil: `action` removes too.
    /// Nothing asks first: removing keeps downloads and reading history, and the next tap adds the series back.
    var remove: (() -> Void)?
}

/// A destructive action that is confirmed first. The control that offers it presents the dialog, anchored to itself.
struct SeriesConfirmation {
    var title: String
    var message: String
    var button: String
    var action: () -> Void
}

struct SeriesShareControl: Equatable {
    var title: String
    var url: URL?
}

struct SeriesTrackingControl {
    var linked: Bool
    var action: () -> Void
}

/// The Download icon button. It opens a panel below the action row listing each scope with what it would queue, then the queue.
struct SeriesDownloadControl {
    /// A missing scope reads as `.empty`, for while the chapter list is loading.
    var rows: [SeriesDownloadScope: SeriesDownloadAvailability]
    var download: (SeriesDownloadScope) -> Void
    /// Adds a Download queue row. Off where that page does not list this source's downloads.
    var showsQueue = true
}

/// What the ⋯ menu in the navigation bar offers. Items the source cannot do are left nil and hidden.
struct SeriesMoreMenu {
    var share: SeriesShareControl?
    /// Opens the series on the source's own site in the in-app browser.
    var openInWebView: (() -> Void)?
    /// The Library name Migrate searches the other sources for.
    var migrateName: String?
    var categories: SeriesCategoriesTarget?
    /// Deletes this series' downloaded chapters, after asking. Nil when there are none, or the source keeps no downloads of its own.
    var removeDownloads: SeriesConfirmation?

    var isEmpty: Bool { share == nil && openInWebView == nil && migrateName == nil && categories == nil && removeDownloads == nil }
}

/// The series page every source uses: cover and title over the cover blurred (`SeriesBackdrop`), the source's rating as stars
/// with its rank and bookmarks, one Continue button with three icon buttons, About, and the chapter list.
/// Holding the title (or an alternative title in About) searches every source for it; holding a genre searches the series'
/// own source, through `genreSearch`.
/// The cover is one view, 116 by 174, clipped to `Theme.coverRadius`. When the caller passes `zoom`, the reader zooms out of
/// what was tapped to open it (Continue or a chapter row) and back into the row of the chapter it is on when it closes.
struct SeriesDetailView: View {
    var title: String
    var author: String?
    var meta: String?
    var about: SeriesAboutInfo
    var chapters: [SeriesChapterItem]
    var heading: String
    var showsChapters: Bool
    var sort: SeriesSortControl?
    var resume: SeriesResumeControl?
    var library: SeriesLibraryControl?
    var tracking: SeriesTrackingControl?
    var download: SeriesDownloadControl?
    var more = SeriesMoreMenu()
    var isLoading: Bool
    var isEmpty: Bool
    var cover: AnyView
    var banner: AnyView = AnyView(EmptyView())
    var footer: AnyView = AnyView(EmptyView())
    /// The caller's namespace; its reader presentation adds `readerZoom(in:)` with the same one.
    var zoom: Namespace.ID?
    /// The chapter the open reader is on (a chapter item's `id`), nil while it is closed. Once the reader moves to another
    /// chapter, the row of the chapter it is on is scrolled into view behind it, and the reader closes into that row.
    var readerChapterID: String?
    /// Opened from a History row: press Continue once the page knows where the reader left off. The caller holds this
    /// false until its chapters and progress are in, so Continue is not pressed on a placeholder.
    var autoResume = false
    /// The series' own source searched for a genre, pushed when a genre chip is held. Nil when the source has no search.
    var genreSearch: ((String) -> AnyView)?
    /// Pull to refresh on the page, asking the source again. Only the page's own list gets it, not its sheets or the
    /// pages pushed from it. Nil leaves the page without one.
    var refresh: (@MainActor @Sendable () async -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var downloadedOnly = false
    @State private var showingSortFilter = false
    @State private var migrating = false
    /// What a hold on the title or a genre is searching; pushed while set.
    @State private var search: SeriesSearch?
    @State private var editingCategories: SeriesCategoriesTarget?
    @State private var autoResumed = false
    @State private var moreActions = SeriesMoreActions()
    @State private var chapterActions = SeriesChapterActions()
    @State private var showingDownloads = false
    @State private var showingQueue = false
    /// Set by the panel's Download queue row; the queue is pushed once the panel has closed.
    @State private var queueAfterPanel = false
    /// The cover's colour, once the cover has drawn; nil keeps `Theme.accent` (also for a cover without colour).
    @State private var coverAccent: Color?
    /// The cover small and blurred, for the backdrop behind the header; nil until the cover draws, and for a placeholder.
    @State private var coverBackdrop: UIImage?
    /// Where the header is as the page scrolls; the backdrop follows it.
    @State private var backdropScroll = SeriesBackdropScroll()
    /// What was tapped last to open the reader: it zooms out of this.
    @State private var zoomOrigin = ReaderZoomAnchor.resume
    /// The open reader has moved on from the chapter it opened on, so it closes into the row of the chapter it is on.
    @State private var readerMoved = false

    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 26

    private var rowInsets: EdgeInsets { EdgeInsets(top: 0, leading: Theme.margin, bottom: 0, trailing: Theme.margin) }

    private var hasDownloadableChapters: Bool { chapters.contains { $0.download.isOffered } }
    private var hasSortFilter: Bool { sort != nil || hasDownloadableChapters }
    private var shownChapters: [SeriesChapterItem] { downloadedOnly ? chapters.filter { $0.download.isDownloaded } : chapters }
    /// What this page and its sheets draw in accent: the cover's colour when it has one.
    private var accent: Color { coverAccent ?? Theme.accent }

    var body: some View {
        ScrollViewReader { proxy in
            pageList
                .onChange(of: readerChapterID) { old, new in
                    if old == nil {
                        readerMoved = false
                    } else if let new, new != old {
                        readerMoved = true
                        followReader(to: new, proxy: proxy)
                    }
                }
        }
        .toolbar {
            if !more.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    SeriesMoreButton(menu: more, actions: moreActions, migrating: $migrating, editingCategories: $editingCategories)
                        .equatable()
                }
            }
        }
        .sheet(isPresented: $showingSortFilter) {
            SeriesSortFilterSheet(sort: sort, showsFilter: hasDownloadableChapters, downloadedOnly: $downloadedOnly)
        }
        .sheet(item: $editingCategories) { SeriesCategoriesSheet(target: $0) }
        .navigationDestination(isPresented: $migrating) {
            if let name = more.migrateName { MigrateTargetView(seriesName: name) }
        }
        .navigationDestination(item: $search) { search in
            switch search {
            case .everySource(let term): GlobalSearchView(term: term)
            case .genre(let genre): genreSearch?(genre)
            }
        }
        .navigationDestination(isPresented: $showingQueue) { DownloadsView() }
        .onChange(of: showingDownloads) { _, open in
            guard !open, queueAfterPanel else { return }
            queueAfterPanel = false
            showingQueue = true
        }
        .task(id: autoResumeReady) { await resumeOnArrival() }
        .tint(accent)
        .environment(\.seriesAccent, accent)
    }

    /// Where the reader zooms back to: what opened it, until it moves on to another chapter; from then on the row of the
    /// chapter it is on, or Continue when the list hides that row (the Downloaded filter).
    private var zoomAnchor: ReaderZoomAnchor {
        guard readerMoved, let current = readerChapterID else { return zoomOrigin }
        return shownChapters.contains { $0.id == current } ? .chapter(current) : .resume
    }

    /// The reader moved on to `id`. Its row is scrolled into view now, while the reader still covers the page, so the
    /// reader can close into it. The least scroll that shows the row, and none when it is already on screen.
    private func followReader(to id: String, proxy: ScrollViewProxy) {
        guard shownChapters.contains(where: { $0.id == id }) else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { proxy.scrollTo(id) }
    }

    private var pageList: some View {
        let anchor = zoomAnchor
        let actions = chapterActions
        let shown = shownChapters
        // Every page redraw lands the newest items here, so a row that was not redrawn still acts on them.
        actions.items = shown
        return List {
            Group {
                header
                if hasActions { actionRow }
                SeriesAboutSection(
                    info: about,
                    searchTitle: { search = .everySource($0) },
                    searchGenre: genreSearch == nil ? nil : { search = .genre($0) }
                )
                banner
                if showsChapters || isLoading || isEmpty { chapterHeader }
            }
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            if showsChapters {
                ForEach(Array(shown.enumerated()), id: \.element.id) { position, chapter in
                    SeriesChapterRow(
                        item: chapter, position: position, zoom: zoom, isZoomSource: anchor == .chapter(chapter.id), actions: actions
                    ) {
                        zoomOrigin = .chapter(chapter.id)
                    }
                    .equatable()
                    .listRowInsets(rowInsets)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
                if downloadedOnly, shownChapters.isEmpty, !chapters.isEmpty {
                    Text("No downloaded chapters")
                        .font(Theme.row)
                        .foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .listRowInsets(rowInsets)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }
            // Only the chapter list waits on the source; the rest of the page is drawn from what is already known.
            if chapters.isEmpty, isLoading || isEmpty {
                Group {
                    if isLoading {
                        ProgressView()
                            .accessibilityLabel("Loading chapters")
                    } else {
                        Text("No chapters")
                            .font(Theme.row)
                            .foregroundStyle(Theme.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 96)
                .listRowInsets(rowInsets)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            footer
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 1)
        .scrollContentBackground(.hidden)
        .background {
            ZStack(alignment: .top) {
                Theme.background
                if let coverBackdrop {
                    SeriesBackdrop(image: coverBackdrop, scroll: backdropScroll)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.3), value: coverBackdrop)
            .ignoresSafeArea()
        }
        .contentMargins(.bottom, 24, for: .scrollContent)
        .modifier(SeriesRefresh(action: refresh))
    }

    private var autoResumeReady: Bool { autoResume && !autoResumed && !isLoading && resume.map { !$0.busy } == true }

    /// Waits out the push first: a reader presented while the page is still sliding in can be dropped.
    private func resumeOnArrival() async {
        guard autoResumeReady else { return }
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled, autoResumeReady, let resume else { return }
        autoResumed = true
        zoomOrigin = .resume
        resume.action()
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .bottom, spacing: 18) {
            cover
                .frame(width: 116, height: 174)
                .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                titleText
                if let credits {
                    Text(credits).font(.subheadline).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
                }
                if let meta, !meta.isEmpty {
                    Text(meta).font(Theme.caption).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !headerStats.isEmpty {
                    SeriesHeaderStatsRow(stats: headerStats).padding(.top, 2)
                }
            }
            .padding(.bottom, 4)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 16)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityRemoveTraits(.isButton)
        .accessibilityAction(named: "Search all sources") { search = .everySource(title) }
        // Set while the cover draws, so a cover already in memory colours the page on its first frame.
        .onPreferenceChange(CoverImageKey.self) {
            coverAccent = SeriesAccent.color(for: $0?.image)
            coverBackdrop = SeriesBackdropArt.image(from: $0?.image)
        }
        // The backdrop ends a little below the header and follows it up the screen.
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { backdropScroll.headerBottom = $0 }
        .onAppear { backdropScroll.headerOnScreen = true }
        .onDisappear { backdropScroll.headerOnScreen = false }
    }

    /// The rating, rank, bookmarks and views the source gives, drawn under the status line rather than in the description.
    private var headerStats: SeriesStats { about.headerStats }

    /// Holding the title searches every source for it; a tap does nothing.
    private var titleText: some View {
        Button(action: {}) {
            Text(title)
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(Theme.label)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        // The header is one element to VoiceOver, so the search is its action there rather than this button's.
        .buttonStyle(LibraryHoldStyle(look: DimOnPressStyle()) { search = .everySource(title) })
        .accessibilityIdentifier("series-title")
    }

    /// The author, then the artist when the source names someone else.
    private var credits: String? {
        var names: [String] = []
        for name in [author, about.artist] {
            guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                  !names.contains(where: { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { continue }
            names.append(name)
        }
        return names.isEmpty ? nil : names.joined(separator: " · ")
    }

    // MARK: Actions

    private var hasActions: Bool { resume != nil || library != nil || tracking != nil || download != nil }

    /// Continue takes the width that is left; the icon buttons are 50 points square. Accessibility sizes stack the two groups.
    private var actionRow: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 10) {
                    if let resume { continueButton(resume) }
                    HStack(spacing: 10) { iconButtons }
                }
            } else {
                HStack(spacing: 10) {
                    if let resume { continueButton(resume) } else { Spacer(minLength: 0) }
                    iconButtons
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.margin)
        .padding(.top, 24)
    }

    @ViewBuilder private var iconButtons: some View {
        if let library { LibraryBookmarkButton(control: library) }
        if let tracking { trackingButton(tracking) }
        if let download { downloadButton(download) }
    }

    /// The one accent-filled control on the page.
    private func continueButton(_ resume: SeriesResumeControl) -> some View {
        Button {
            zoomOrigin = .resume
            resume.action()
        } label: {
            HStack(spacing: 8) {
                if resume.busy {
                    ProgressView().tint(Theme.onAccent)
                } else {
                    Image(systemName: "play.fill").font(.system(size: 14, weight: .semibold))
                }
                Text(resume.title).lineLimit(1).minimumScaleFactor(0.75)
            }
            .font(Theme.row.weight(.semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(accent, in: RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
            .opacity(resume.busy ? 0.55 : 1)
            .contentShape(RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
        }
        .disabled(resume.busy)
        .accessibilityLabel(resume.accessibilityLabel)
        .modifier(ResumeIdentifier(identifier: resume.identifier))
        .readerZoomSource(in: zoom, id: "resume", isActive: zoomAnchor == .resume)
    }

    private func trackingButton(_ control: SeriesTrackingControl) -> some View {
        Button(action: control.action) { SeriesIconTile(symbol: "link", tint: Theme.label) }
            .accessibilityLabel("Tracking")
            .accessibilityValue(control.linked ? "Linked" : "")
    }

    /// A popover rather than a menu: a menu grows over the row and hides Continue and the other buttons, the popover hangs below it.
    private func downloadButton(_ control: SeriesDownloadControl) -> some View {
        Button { showingDownloads = true } label: {
            SeriesIconTile(symbol: "arrow.down.to.line", tint: Theme.label)
        }
        .accessibilityLabel("Download chapters")
        .popover(isPresented: $showingDownloads) {
            SeriesDownloadPanel(control: control) { scope in
                showingDownloads = false
                control.download(scope)
            } close: {
                showingDownloads = false
            } openQueue: {
                queueAfterPanel = true
                showingDownloads = false
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    // MARK: Chapters

    private var chapterHeader: some View {
        HStack(spacing: 0) {
            Text(chapters.isEmpty && isLoading ? "Chapters" : heading)
                .font(Theme.sectionHeader)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if hasSortFilter {
                Button { showingSortFilter = true } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.label)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sort and filter chapters")
                .accessibilityValue(SeriesDetailCopy.sortFilterValue(newestFirst: sort?.newestFirst, downloadedOnly: downloadedOnly))
            }
        }
        .padding(.leading, Theme.margin)
        .padding(.trailing, hasSortFilter ? 12 : Theme.margin)
        .padding(.top, Theme.sectionGap)
        .padding(.bottom, 6)
    }
}

/// `refreshable` only when the page has a refresh, so a page without one doesn't show the spinner for nothing.
private struct SeriesRefresh: ViewModifier {
    let action: (@MainActor @Sendable () async -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content.refreshable { await action() }
        } else {
            content
        }
    }
}

// MARK: More

/// What the ⋯ menu shows, without its actions.
private struct SeriesMoreItems: Equatable {
    struct Prompt: Equatable {
        var title: String
        var message: String
        var button: String
    }

    var share: SeriesShareControl?
    var openInWebView: Bool
    var migrate: Bool
    var categories: Bool
    var removeDownloads: Prompt?

    init(_ menu: SeriesMoreMenu) {
        share = menu.share
        openInWebView = menu.openInWebView != nil
        migrate = menu.migrateName != nil
        categories = menu.categories != nil
        removeDownloads = menu.removeDownloads.map { Prompt(title: $0.title, message: $0.message, button: $0.button) }
    }
}

/// The page's newest ⋯ menu. A reference, so the button runs the current actions without being redrawn for them.
@MainActor
private final class SeriesMoreActions {
    var menu = SeriesMoreMenu()
}

/// The ⋯ button in the navigation bar. A menu that is open there closes as soon as its toolbar item is redrawn, and the
/// series page redraws for its own reasons while the menu is up: the chapter list arriving, a save, each page a download
/// fetches. So the button redraws only when what the menu shows changes, and reads its actions from `actions` when one is picked.
private struct SeriesMoreButton: View, Equatable {
    private let items: SeriesMoreItems
    private let actions: SeriesMoreActions
    @Binding private var migrating: Bool
    @Binding private var editingCategories: SeriesCategoriesTarget?
    @State private var confirmingRemoveDownloads = false

    init(menu: SeriesMoreMenu, actions: SeriesMoreActions, migrating: Binding<Bool>, editingCategories: Binding<SeriesCategoriesTarget?>) {
        items = SeriesMoreItems(menu)
        // Every page redraw builds this value, so the newest actions land here even when the button itself is not redrawn.
        actions.menu = menu
        self.actions = actions
        _migrating = migrating
        _editingCategories = editingCategories
    }

    nonisolated static func == (lhs: SeriesMoreButton, rhs: SeriesMoreButton) -> Bool {
        lhs.items == rhs.items && lhs.actions === rhs.actions
    }

    var body: some View {
        let menu = Menu {
            if let share = items.share {
                if let url = share.url {
                    ShareLink(item: url, subject: Text(share.title)) { Label("Share", systemImage: "square.and.arrow.up") }
                } else {
                    ShareLink(item: share.title) { Label("Share", systemImage: "square.and.arrow.up") }
                }
            }
            if items.openInWebView {
                Button("Open in browser", systemImage: "globe") { actions.menu.openInWebView?() }
            }
            if items.migrate {
                Button("Migrate", systemImage: "arrow.triangle.swap") { migrating = true }
            }
            if items.categories {
                Button("Edit categories", systemImage: "folder") { editingCategories = actions.menu.categories }
            }
            if items.removeDownloads != nil {
                Button("Remove downloads", systemImage: "trash", role: .destructive) { confirmingRemoveDownloads = true }
            }
        } label: {
            Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("More")
        // The prompt hangs off the button only when the menu offers Remove downloads; otherwise nothing else is attached to it.
        if let prompt = items.removeDownloads {
            menu.seriesConfirmation(
                SeriesConfirmation(title: prompt.title, message: prompt.message, button: prompt.button) {
                    actions.menu.removeDownloads?.action()
                },
                isPresented: $confirmingRemoveDownloads
            )
        } else {
            menu
        }
    }
}

/// A 50-point tile on the raised surface; only the glyph carries colour.
private struct SeriesIconTile: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 50, height: 50)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
    }
}

/// What the Download button opens: Next chapter, Next 5, Next 10, All unread and All, then Download queue.
/// Every row says what it would do: how many chapters it queues, or that they are already downloaded, queued or read.
/// A row with nothing to queue keeps full-strength text, so it reads as done rather than blocked; tapping it just closes the panel.
private struct SeriesDownloadPanel: View {
    let control: SeriesDownloadControl
    var choose: (SeriesDownloadScope) -> Void
    var close: () -> Void
    var openQueue: () -> Void

    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 290

    var body: some View {
        VStack(spacing: 0) {
            ForEach(SeriesDownloadScope.allCases, id: \.self) { scope in
                row(scope, control.rows[scope] ?? .empty)
            }
            if control.showsQueue {
                Rectangle()
                    .fill(Theme.separator)
                    .frame(height: Theme.hairline)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 20)
                Button(action: openQueue) {
                    line {
                        Text("Download queue").foregroundStyle(Theme.label)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.secondary)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .padding(.vertical, 8)
        // An accessibility size would otherwise ask for a popover wider than the phone.
        .frame(width: min(width, 340))
        .buttonStyle(.plain)
    }

    private func row(_ scope: SeriesDownloadScope, _ availability: SeriesDownloadAvailability) -> some View {
        Button {
            if availability.count > 0 { choose(scope) } else { close() }
        } label: {
            line {
                Text(scope.title)
                    .foregroundStyle(Self.applies(availability) ? Theme.label : Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                trailing(availability)
            }
        }
        .accessibilityValue(Self.spoken(availability))
        .accessibilityHint(availability.count > 0 ? "Adds them to the download queue" : "")
    }

    @ViewBuilder private func trailing(_ availability: SeriesDownloadAvailability) -> some View {
        switch availability {
        case .ready(let count):
            Text("\(count)")
                .monospacedDigit()
                .foregroundStyle(Theme.secondary)
                .accessibilityHidden(true)
        case .downloaded:
            status("Downloaded", symbol: "checkmark.circle.fill")
        case .queued:
            status("Queued", symbol: "arrow.down.circle.dotted")
        case .allRead:
            status("All read", symbol: nil)
        case .empty:
            EmptyView()
        }
    }

    private func status(_ text: String, symbol: String?) -> some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.subheadline)
        .foregroundStyle(Theme.secondary)
        .accessibilityHidden(true)
    }

    private func line<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12, content: content)
            .font(.body)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
    }

    /// False once every chapter is read or before the list is in: there is no next chapter to talk about.
    private static func applies(_ availability: SeriesDownloadAvailability) -> Bool {
        switch availability {
        case .ready, .downloaded, .queued: true
        case .allRead, .empty: false
        }
    }

    private static func spoken(_ availability: SeriesDownloadAvailability) -> String {
        switch availability {
        case .ready(let count): "\(count) \(count == 1 ? "chapter" : "chapters")"
        case .downloaded: "Downloaded"
        case .queued: "Queued"
        case .allRead: "All read"
        case .empty: "Loading"
        }
    }
}

/// The page's newest chapter items, in the order the list shows them. A reference, so a row that was not redrawn still
/// runs the current actions: a row is redrawn only when what it shows changes (its position included), and its actions
/// (which capture the chapter's place in the list) are looked up here when one is used.
@MainActor
private final class SeriesChapterActions {
    var items: [SeriesChapterItem] = []

    /// The row at `key.position`. By position rather than id, since a source can list the same chapter id twice.
    func item(_ key: SeriesChapterRowLook.Key) -> SeriesChapterItem? {
        if items.indices.contains(key.position), items[key.position].id == key.id { return items[key.position] }
        return items.first { $0.id == key.id }
    }

    func open(_ key: SeriesChapterRowLook.Key) { item(key)?.open() }

    func download(_ key: SeriesChapterRowLook.Key) {
        if case .ready(let start) = item(key)?.download { start() }
    }

    func openDownloaded(_ key: SeriesChapterRowLook.Key) {
        if case .done(let open?) = item(key)?.download { open() }
    }

    func markRead(_ key: SeriesChapterRowLook.Key) { item(key)?.markRead?() }

    func markPreviousRead(_ key: SeriesChapterRowLook.Key) { item(key)?.markPreviousRead?() }
}

/// What a chapter row shows, without its actions, so rows can be compared.
private struct SeriesChapterRowLook: Equatable, Sendable {
    enum Download: Equatable, Sendable {
        case unavailable
        case ready
        case busy
        /// `canOpen` is false while the file is still being imported.
        case done(canOpen: Bool)
    }

    /// Which row: the chapter's id and where the list shows it.
    struct Key: Equatable, Sendable {
        var id: String
        var position: Int
    }

    var key: Key
    var id: String { key.id }
    var title: String
    var subtitle: String?
    var read: SeriesReadState
    var progress: String?
    var isNew: Bool
    var download: Download
    var enabled: Bool
    var opening: Bool
    var canMarkRead: Bool
    var canMarkPreviousRead: Bool
    var isZoomSource: Bool

    init(_ item: SeriesChapterItem, position: Int, isZoomSource: Bool) {
        key = Key(id: item.id, position: position)
        title = item.title
        subtitle = item.subtitle
        read = item.read
        progress = item.progress
        isNew = item.isNew
        switch item.download {
        case .unavailable: download = .unavailable
        case .ready: download = .ready
        case .busy: download = .busy
        case .done(let open): download = .done(canOpen: open != nil)
        }
        enabled = item.enabled
        opening = item.opening
        canMarkRead = item.markRead != nil
        canMarkPreviousRead = item.markPreviousRead != nil
        self.isZoomSource = isZoomSource
    }
}

/// One quiet chapter row with the download control on the right. Download and Mark read are also on the swipe; the long-press adds Mark previous as read.
/// Equatable on what it shows: the page redraws for many reasons (a tap, the reader opening or closing, a saved place),
/// and a long web novel has thousands of rows, each with a menu, swipe actions and a zoom source to rebuild.
private struct SeriesChapterRow: View, Equatable {
    private let item: SeriesChapterRowLook
    private let zoom: Namespace.ID?
    private let actions: SeriesChapterActions
    /// Runs before the chapter opens, so the page knows the reader was opened from this row.
    private let onOpen: () -> Void
    @Environment(\.seriesAccent) private var accent

    /// `position`: where the list shows the row. `isZoomSource`: the reader zooms out of, or back into, this row.
    init(
        item: SeriesChapterItem, position: Int, zoom: Namespace.ID?, isZoomSource: Bool, actions: SeriesChapterActions,
        onOpen: @escaping () -> Void
    ) {
        self.item = SeriesChapterRowLook(item, position: position, isZoomSource: isZoomSource)
        self.zoom = zoom
        self.actions = actions
        self.onOpen = onOpen
    }

    nonisolated static func == (lhs: SeriesChapterRow, rhs: SeriesChapterRow) -> Bool {
        lhs.item == rhs.item && lhs.actions === rhs.actions
    }

    private var accessibilityText: String {
        var parts = [item.title]
        if let subtitle = item.subtitle, !subtitle.isEmpty { parts.append(subtitle) }
        parts.append(item.progress ?? item.read.label)
        if item.isNew { parts.append("New") }
        return parts.joined(separator: ", ")
    }

    private var detail: Text? {
        let subtitle = item.subtitle?.isEmpty == false ? item.subtitle : nil
        switch (subtitle, item.progress) {
        case (nil, nil):
            return nil
        case (let subtitle?, nil):
            return Text(subtitle)
        case (nil, let progress?):
            return Text(progress).foregroundStyle(accent)
        case (let subtitle?, let progress?):
            return Text(subtitle) + Text(" · " + progress).foregroundStyle(accent)
        }
    }

    private var hasMenu: Bool {
        if case .ready = item.download { return true }
        if case .done(true) = item.download { return true }
        return item.canMarkRead || item.canMarkPreviousRead
    }

    var body: some View {
        let id = item.id
        let key = item.key
        HStack(spacing: 4) {
            Button {
                onOpen()
                actions.open(key)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            if item.isNew {
                                Circle().fill(accent).frame(width: 8, height: 8)
                            }
                            Text(item.title)
                                .font(Theme.row.weight(.medium))
                                .foregroundStyle(item.read == .read ? Theme.secondary : Theme.label)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let detail {
                            detail
                                .font(Theme.caption)
                                .foregroundStyle(Theme.secondary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    if item.opening { ProgressView() }
                }
                .padding(.vertical, 10)
                .frame(minHeight: 64)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!item.enabled)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.isButton)
            SeriesChapterDownloadButton(title: item.title, download: item.download, start: { actions.download(key) }, open: { actions.openDownloaded(key) })
        }
        .readerZoomSource(in: zoom, id: "chapter:" + id, isActive: item.isZoomSource)
        .overlay(alignment: .top) { Rectangle().fill(Theme.separator).frame(height: 0.5) }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if case .ready = item.download {
                Button("Download", systemImage: "arrow.down.to.line") { actions.download(key) }.tint(Theme.secondary)
            }
            if item.canMarkRead {
                Button("Mark as read", systemImage: "checkmark") { actions.markRead(key) }.tint(accent)
            }
        }
        .modifier(ChapterContextMenu(item: item, actions: actions, enabled: hasMenu))
    }
}

/// The trailing download control on a chapter row: a download glyph, a spinner while it fetches, a check once it is on the device.
/// Nothing for a source that cannot download, so those rows keep their full width.
private struct SeriesChapterDownloadButton: View {
    let title: String
    let download: SeriesChapterRowLook.Download
    let start: () -> Void
    let open: () -> Void

    var body: some View {
        switch download {
        case .unavailable:
            EmptyView()
        case .ready:
            Button(action: start) {
                glyph("arrow.down.circle", tint: Theme.label)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Download \(title)")
        case .busy:
            ProgressView()
                .frame(width: 44, height: 44)
                .accessibilityLabel("Downloading \(title)")
        case .done(let canOpen):
            Button(action: open) {
                glyph("checkmark.circle.fill", tint: Theme.secondary)
            }
            .buttonStyle(.plain)
            .disabled(!canOpen)
            .accessibilityLabel("Downloaded \(title)")
            .accessibilityHint("Opens the downloaded copy")
        }
    }

    private func glyph(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 22, weight: .regular))
            .foregroundStyle(tint)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

private struct ChapterContextMenu: ViewModifier {
    let item: SeriesChapterRowLook
    let actions: SeriesChapterActions
    let enabled: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            let key = item.key
            content.contextMenu {
                switch item.download {
                case .ready:
                    Button("Download", systemImage: "arrow.down.to.line") { actions.download(key) }
                case .done(true):
                    Button("Open downloaded copy", systemImage: "checkmark.circle") { actions.openDownloaded(key) }
                default:
                    EmptyView()
                }
                if item.canMarkRead {
                    Button("Mark as read", systemImage: "checkmark") { actions.markRead(key) }
                }
                if item.canMarkPreviousRead {
                    Button("Mark previous as read", systemImage: "text.badge.checkmark") { actions.markPreviousRead(key) }
                }
            }
        } else {
            content
        }
    }
}

/// Newest/oldest and the Downloaded filter for the chapter list. Edits apply at once, behind the sheet.
private struct SeriesSortFilterSheet: View {
    var sort: SeriesSortControl?
    var showsFilter: Bool
    @Binding var downloadedOnly: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.seriesAccent) private var accent

    var body: some View {
        NavigationStack {
            ThemedList {
                if let sort {
                    Section("Sort") {
                        sortRow("Newest first", selected: sort.newestFirst) { sort.set(true) }
                        sortRow("Oldest first", selected: !sort.newestFirst) { sort.set(false) }
                    }
                }
                if showsFilter {
                    Section("Filter") {
                        Toggle("Downloaded", isOn: $downloadedOnly)
                    }
                }
            }
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }

    private func sortRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(Theme.label)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(accent) }
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// In library: a switch. The bookmark is filled and accent while the series is saved, outline otherwise, and a tap
/// swaps it at once with no prompt, press dimming or symbol animation.
private struct LibraryBookmarkButton: View {
    let control: SeriesLibraryControl
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @Environment(\.seriesAccent) private var accent
    @State private var taps = 0

    /// In the Library a tap removes; out of it, `action` adds.
    private func perform(_ action: () -> Void) {
        if control.inLibrary, let remove = control.remove {
            remove()
        } else {
            action()
        }
    }

    var body: some View {
        Button {
            if control.haptics { taps += 1 }
            perform(control.action)
        } label: {
            Image(systemName: control.inLibrary ? "bookmark.fill" : "bookmark")
                .contentTransition(.identity)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(control.inLibrary ? accent : Theme.label)
                .frame(width: 50, height: 50)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
        }
        .buttonStyle(InstantButtonStyle())
        .transaction { $0.animation = nil }
        .accessibilityLabel(control.inLibrary ? "In Library" : "Add to Library")
        .accessibilityHint(control.hint)
        .sensoryFeedback(.impact(weight: .light), trigger: taps) { _, _ in control.haptics && hapticsEnabled }
        .modifier(LibraryLongPress(inLibrary: control.inLibrary, action: control.longPress.map { longPress -> () -> Void in { perform(longPress) } }))
    }
}

private struct LibraryLongPress: ViewModifier {
    let inLibrary: Bool
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let longPress = action {
            content.contextMenu {
                if inLibrary {
                    Button("Remove from Library", role: .destructive, action: longPress)
                } else {
                    Button("Add to Library", action: longPress)
                }
            }
        } else {
            content
        }
    }
}

extension View {
    /// Presents `confirmation` as a dialog attached to this view, so on iPad and in iOS 26 popovers it points at the control
    /// that asked instead of the corner of the screen.
    func seriesConfirmation(_ confirmation: SeriesConfirmation?, isPresented: Binding<Bool>) -> some View {
        confirmationDialog(confirmation?.title ?? "", isPresented: isPresented, titleVisibility: .visible) {
            if let confirmation {
                Button(confirmation.button, role: .destructive, action: confirmation.action)
            }
        } message: {
            if let confirmation { Text(confirmation.message) }
        }
    }
}

private struct ResumeIdentifier: ViewModifier {
    let identifier: String?

    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

/// What a hold on the series page searches.
private enum SeriesSearch: Hashable {
    /// Every source, for the series' title or one of its alternative titles.
    case everySource(String)
    /// The series' own source, for a genre.
    case genre(String)
}

/// What the reader zooms out of and back into on the series page.
private enum ReaderZoomAnchor: Equatable {
    /// The Continue button.
    case resume
    /// The row of the chapter with this id.
    case chapter(String)
}

/// The id the reader's zoom looks for. One view on the series page carries it at a time.
private let readerZoomSourceID = "reader"

/// The reader opens as a zoom out of what was tapped on the series page (Continue or a chapter row) on iOS 18+, and closes
/// into the row of the chapter it is on. iOS 17 and Reduce Motion keep the full-screen slide-up.
/// The series page marks its sources with `readerZoomSource`; add `readerZoom` to the view a `fullScreenCover` presents,
/// with the same namespace.
extension View {
    /// Every candidate stays a source under its own `id`, and the active one takes the reader's id instead, so moving the
    /// zoom from one view to another changes no view's identity.
    @ViewBuilder fileprivate func readerZoomSource(in namespace: Namespace.ID?, id: String, isActive: Bool) -> some View {
        if #available(iOS 18, *), let namespace {
            matchedTransitionSource(id: isActive ? readerZoomSourceID : id, in: namespace) {
                $0.clipShape(RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
            }
        } else {
            self
        }
    }

    func readerZoom(in namespace: Namespace.ID) -> some View { modifier(ReaderZoom(namespace: namespace)) }
}

private struct ReaderZoom: ViewModifier {
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18, *), !reduceMotion {
            content.navigationTransition(.zoom(sourceID: readerZoomSourceID, in: namespace))
        } else {
            content
        }
    }
}
