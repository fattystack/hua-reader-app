import ReaderCore
import SwiftData
import SwiftUI

/// What the novel reader shows, and what it does with the reader's place. Built by whoever opens the reader:
/// `NovelReaderView` for an imported EPUB, the plugin novel page for a novel from a source.
struct NovelBook {
    /// The book's name, under the chapter title in the top bar.
    var title: String
    var chapters: [NovelChapter]
    var content: any NovelContent
    var start: NovelLocation
    /// Called with each new position. Not called in incognito.
    var record: @MainActor (NovelLocation) -> Void
    /// Called once when the end of the last chapter is reached. Not called in incognito.
    var finished: @MainActor () -> Void = {}
    /// Called when a chapter changes and when the reader closes.
    var save: @MainActor () -> Void = {}
}

/// An imported novel in the library: the EPUB served out of its archive, its place kept on the comic record.
struct NovelReaderView: View {
    let comic: ComicRecord
    @Environment(\.modelContext) private var modelContext
    @Environment(Trackers.self) private var tracking

    struct Missing: LocalizedError {
        var errorDescription: String? { "This novel’s file is missing or unreadable. Try deleting and re-importing it." }
    }

    var body: some View {
        NovelBookReader { try await load() }
    }

    private func load() async throws -> NovelBook {
        let id = comic.id
        let loaded: (NovelManifest, EPUBArchive)? = await Task.detached {
            guard let manifest = try? LibraryFiles.readNovelManifest(id: id),
                  let archive = try? EPUBArchive(url: LibraryFiles.novelURL(id: id)) else { return nil }
            return (manifest, archive)
        }.value
        guard let loaded, !loaded.0.chapters.isEmpty else { throw Missing() }
        let (manifest, archive) = loaded
        let comic = comic
        let context = modelContext
        let tracking = tracking
        if comic.pageCount != manifest.chapters.count { comic.pageCount = manifest.chapters.count }
        if Privacy.recordsProgress { comic.lastReadAt = .now }
        try? context.save()
        let series = comic.seriesName.flatMap { $0.isEmpty || $0 == comic.title ? nil : $0 }
        return NovelBook(
            title: series ?? comic.title,
            chapters: manifest.chapters,
            content: EPUBContent(archive: archive),
            start: comic.novelLocation.clamped(chapterCount: manifest.chapters.count),
            record: { location in
                // Only what changed is written: each write redraws the views watching this comic.
                if comic.lastPage != location.chapter { comic.lastPage = location.chapter }
                if comic.lastProgression != location.progression { comic.lastProgression = location.progression }
                if comic.lastReadAt.map({ Date.now.timeIntervalSince($0) > 60 }) ?? true { comic.lastReadAt = .now }
            },
            finished: {
                let title = comic.title
                let series = comic.seriesName ?? comic.title
                Task { await tracking.recordFinished(title: title, series: series) }
            },
            save: { try? context.save() }
        )
    }
}

/// The text reader. One chapter is on screen at a time, turned a page at a time (or scrolled); the Reading sheet
/// restyles it in place. The chrome is the manga reader's: the top bar, and the pill with the page slider between
/// the chapter arrows and the settings button. Position is kept as a chapter and a fraction of it.
struct NovelBookReader: View {
    let load: @MainActor () async throws -> NovelBook
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ReaderDisplaySettings.keepAwakeKey) private var keepAwake = true
    /// Not `@AppStorage`: the slider moves it many times a second, and only the dimming should redraw for that.
    private let brightness = ReaderBrightness.shared
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage(ReaderDisplaySettings.spreadsKey) private var spreadsOn = true
    /// Two text pages per screen, as the manga reader shows two pages: the open foldable or an iPad in landscape.
    @State private var spread = false
    @AppStorage(Privacy.incognitoKey) private var incognito = false
    @Environment(\.scenePhase) private var scenePhase

    @State private var book: NovelBook?
    @State private var failure: String?
    @State private var settings = NovelReaderSettings.load(from: .standard)
    @State private var controller = NovelPageController()
    @State private var chapter = 0
    /// Where the reader is, and the place not yet handed to `book.record`. Not observed: it changes on every scroll
    /// frame, and redrawing the reader (or saving the place) that often starves the web view of the main thread.
    @State private var position = NovelReadingPosition()
    /// The page (screen) of the chapter on show, and how many it has, as the page script counts them.
    @State private var page = 0
    @State private var pages = 1
    /// Where the chapter opens once its page script reports ready.
    @State private var pendingProgression = 0.0
    /// Neighbouring chapters are fetched once the chapter on screen reports ready.
    @State private var prefetchPending = false
    @State private var loadToken = 0
    @State private var chrome = false
    @State private var showSettings = false
    @State private var showChapters = false
    /// "All chapters" in the Reading sheet: the list opens once that sheet has gone, since two cannot overlap.
    @State private var chaptersAfterSettings = false
    @State private var notedFinish = false

    private var colors: NovelColors { settings.colors }
    private var background: Color { Color(novelHex: colors.background) }

    private var chapters: [NovelChapter] { book?.chapters ?? [] }

    private var previousTitle: String? {
        guard chapter > 0, chapter - 1 < chapters.count else { return nil }
        return chapters[chapter - 1].displayTitle(index: chapter - 1)
    }

    private var nextTitle: String? {
        guard chapter + 1 < chapters.count else { return nil }
        return chapters[chapter + 1].displayTitle(index: chapter + 1)
    }

    private var timeLeft: String? {
        guard !chapters.isEmpty else { return nil }
        let manifest = NovelManifest(title: "", author: nil, language: nil, chapters: chapters)
        return NovelProgress.timeLeftText(characters: manifest.charactersLeft(from: NovelLocation(chapter: chapter, progression: position.progression)))
    }

    private var previousAction: (() -> Void)? {
        guard chapter > 0 else { return nil }
        return { openPrevious() }
    }

    private var nextAction: (() -> Void)? {
        guard chapter + 1 < chapters.count else { return nil }
        return { openNext() }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                background.ignoresSafeArea()
                if let failure {
                    missing(failure)
                } else if let book, chapter < book.chapters.count {
                    NovelWebView(
                        content: book.content, chapterPath: book.chapters[chapter].path, loadToken: loadToken,
                        paged: settings.paged, background: UIColor(background), controller: controller, onEvent: handle
                    )
                    ReaderDimming(brightness: brightness)
                    if chrome {
                        chromeOverlay(book, safeArea: geo.safeAreaInsets).transition(.opacity)
                    } else {
                        ReaderPagePill(page: page, count: pages, incognito: incognito)
                    }
                } else {
                    ProgressView()
                        .tint(colors.isDark ? Color.white : Color.black)
                        .accessibilityLabel("Opening novel")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: geo.size, initial: true) { _, size in spread = readerPerSlot(spreads: spreadsOn, size: size) == 2 }
            .onChange(of: spreadsOn) { _, on in spread = readerPerSlot(spreads: on, size: geo.size) == 2 }
        }
        .animation(.easeInOut(duration: 0.2), value: chrome)
        .statusBarHidden(!chrome)
        .task { await start() }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = keepAwake
            brightness.reload()
        }
        .onChange(of: keepAwake) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            brightness.save()
            flushRecord()
            book?.save()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            brightness.save()
            flushRecord()
            book?.save()
        }
        .onChange(of: settings) { _, updated in
            updated.save(to: .standard)
            controller.apply(css: updated.css(), paged: updated.paged, spread: spread)
        }
        .onChange(of: spread) { _, two in
            controller.apply(css: settings.css(), paged: settings.paged, spread: two)
        }
        .modifier(PageHaptic(enabled: hapticsEnabled && book != nil, page: page))
        .sheet(isPresented: $showSettings, onDismiss: {
            if chaptersAfterSettings {
                chaptersAfterSettings = false
                showChapters = true
            }
        }) {
            NovelReadingSheet(
                settings: $settings,
                brightness: brightness.binding,
                keepAwake: $keepAwake,
                previousTitle: previousTitle,
                nextTitle: nextTitle,
                openPrevious: { showSettings = false; openPrevious() },
                openNext: { showSettings = false; openNext() },
                showChapters: {
                    chaptersAfterSettings = true
                    showSettings = false
                }
            )
        }
        .sheet(isPresented: $showChapters) {
            NovelChaptersSheet(chapters: chapters, current: chapter) { open($0, at: 0) }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .fullScreenReader()
    }

    private func missing(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
            Text("Can’t open this novel")
                .font(.title3.weight(.semibold))
            Text(message)
                .font(.body)
                .multilineTextAlignment(.center)
                .opacity(0.8)
            Button("Back") { dismiss() }
                .accentButton()
        }
        .foregroundStyle(colors.isDark ? Color.white : Color.black)
        .padding(32)
    }

    /// The manga reader's chrome: the book over the chapter (and the time left) on top, the control pill below.
    private func chromeOverlay(_ book: NovelBook, safeArea: EdgeInsets) -> some View {
        let chapterTitle = book.chapters[chapter].displayTitle(index: chapter)
        return VStack(spacing: 0) {
            ReaderTopBar(
                title: book.title,
                subtitle: [chapterTitle, timeLeft].compactMap { $0 }.joined(separator: " · "),
                incognito: incognito,
                backSymbol: "chevron.backward",
                backLabel: "Back to library",
                safeArea: safeArea,
                onBack: { dismiss() }
            )
            .modifier(ChapterJumpActions(previous: previousAction, next: nextAction))
            Spacer()
            if !showSettings {
                ReaderBottomBar(
                    page: page,
                    count: pages,
                    rtl: false,
                    goTo: { controller.goTo(page: $0) },
                    previousChapter: previousAction,
                    nextChapter: nextAction,
                    onSettings: { showSettings = true }
                )
                .readerBottomBarPlacement(safeArea: safeArea)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .tint(Theme.accent)
    }

    // MARK: Loading and position

    private func start() async {
        do {
            let loaded = try await load()
            guard !loaded.chapters.isEmpty else {
                failure = "This novel has no chapters."
                return
            }
            let location = loaded.start.clamped(chapterCount: loaded.chapters.count)
            chapter = location.chapter
            position.progression = location.progression
            pendingProgression = location.progression
            notedFinish = false
            book = loaded
            loadToken += 1
            prefetchPending = true
        } catch {
            failure = error.localizedDescription
        }
    }

    private func handle(_ event: NovelPageEvent) {
        switch event {
        case .ready:
            controller.apply(css: settings.css(), paged: settings.paged, spread: spread)
            if chapter < chapters.count {
                controller.setChapters(current: chapters[chapter].displayTitle(index: chapter), previous: previousTitle, next: nextTitle)
            }
            controller.goTo(pendingProgression)
            // Neighbours are fetched once this chapter is in, so they don't compete with it for the source.
            if prefetchPending {
                prefetchPending = false
                prefetch(around: chapter)
            }
        case .progress(let value, let atEnd, let newPage, let count):
            position.progression = value
            // Only a new page or page count redraws the reader; the fraction changes on every frame.
            if pages != count { pages = count }
            if page != newPage { page = newPage }
            record(value, atEnd: atEnd)
        case .tap(let x, _):
            if chrome {
                // With the bars up, a tap anywhere on the page puts them away, as in the manga reader.
                chrome = false
            } else if !settings.paged {
                // In scroll the text moves only under the finger: a tap anywhere shows the bars, and never scrolls.
                chrome = true
            } else if x < ReaderTapZones.menuStart {
                controller.page(forward: false)
            } else if x >= ReaderTapZones.menuEnd {
                controller.page(forward: true)
            } else {
                chrome = true
            }
        case .edge(let forward):
            if forward {
                // A last chapter that fits on one screen never scrolls to its end; turning past it finishes the book.
                if chapter == chapters.count - 1 { record(1, atEnd: true) }
                openNext()
            } else {
                openPrevious()
            }
        case .previous:
            openPrevious()
        case .next:
            openNext()
        case .link(let href):
            openLink(href)
        }
    }

    /// Notes the place. It reaches the book (and the database, which redraws every view watching it, such as a plugin
    /// novel's page under the reader listing thousands of chapters) once scrolling settles but no more than every
    /// `NovelReadingPosition.minInterval`, and at once on a chapter change, close or backgrounding.
    private func record(_ value: Double, atEnd: Bool) {
        guard Privacy.recordsProgress, let book, !chapters.isEmpty else { return }
        let now = Date.now
        if position.pending == nil { position.firstPendingAt = now }
        position.pending = NovelLocation(chapter: chapter, progression: atEnd ? 1 : value)
        position.lastEventAt = now
        if atEnd, chapter == chapters.count - 1, !notedFinish {
            notedFinish = true
            flushRecord()
            book.save()
            book.finished()
            return
        }
        guard position.flushTask == nil else { return }
        position.flushTask = Task { @MainActor in
            // Sleeps until the place is due rather than checking a few times a second; scrolling meanwhile moves the
            // due time, so it is worked out again on waking.
            while !Task.isCancelled {
                let wait = position.flushDue.timeIntervalSinceNow
                if wait <= 0 { break }
                try? await Task.sleep(for: .seconds(wait))
            }
            // A cancelled wait was replaced (or flushed) by whoever cancelled it.
            guard !Task.isCancelled else { return }
            position.flushTask = nil
            flushRecord()
        }
    }

    /// Hands the noted place to the book now.
    private func flushRecord() {
        position.flushTask?.cancel()
        position.flushTask = nil
        guard let pending = position.pending else { return }
        position.pending = nil
        guard Privacy.recordsProgress else { return }
        position.lastFlushAt = .now
        book?.record(pending)
    }

    /// Starts fetching the next chapters (and the one before), so turning to them does not wait on the source.
    private func prefetch(around index: Int) {
        guard let book else { return }
        let paths = [index + 1, index + 2, index - 1]
            .filter { book.chapters.indices.contains($0) }
            .map { book.chapters[$0].path }
        book.content.prefetch(paths: paths)
    }

    /// Shows chapter `index` from `progression` (1 opens at its end, for stepping back).
    private func open(_ index: Int, at progression: Double) {
        guard index >= 0, index < chapters.count else { return }
        if index == chapter {
            controller.goTo(progression)
            return
        }
        flushRecord()
        chapter = index
        position.progression = progression
        pendingProgression = progression
        page = 0
        pages = 1
        if Privacy.recordsProgress {
            position.lastFlushAt = .now
            book?.record(NovelLocation(chapter: index, progression: progression))
        }
        // Not saved here: a save mid-turn redraws every screen behind the reader while the chapter loads. The
        // context saves on its own, and the reader saves when it closes or the app goes to the background.
        loadToken += 1
        prefetchPending = true
    }

    private func openNext() {
        guard chapter + 1 < chapters.count else { return }
        open(chapter + 1, at: 0)
    }

    private func openPrevious() {
        guard chapter > 0 else { return }
        open(chapter - 1, at: 1)
    }

    /// A link to another document of the book opens that chapter; anything else is ignored.
    private func openLink(_ href: String) {
        guard !href.contains("://"), !href.hasPrefix("mailto:"), chapter < chapters.count else { return }
        if href.hasPrefix("#") { return }
        let path = EPUB.resolve(href, relativeTo: chapters[chapter].path)
        guard let index = chapters.firstIndex(where: { $0.path == path }) else { return }
        open(index, at: 0)
    }
}

/// The reader's place between saves. A plain class, so writing it does not redraw anything.
@MainActor
final class NovelReadingPosition {
    /// Quiet time after the last scroll before the place is saved.
    static let settle: TimeInterval = 1
    /// The least time between two saves of the place inside a chapter. Each save redraws every screen watching the
    /// book, and a plugin novel's page under the reader lists all its chapters (thousands, for a long web novel), so
    /// the place is not saved at every pause in scrolling. Closing, backgrounding and changing chapter save at once.
    static let minInterval: TimeInterval = 30
    /// The longest a place waits while scrolling goes on.
    static let maxDelay: TimeInterval = 60

    var progression = 0.0
    var pending: NovelLocation?
    var firstPendingAt = Date.distantPast
    var lastEventAt = Date.distantPast
    /// When the place last reached the book.
    var lastFlushAt = Date.distantPast
    var flushTask: Task<Void, Never>?

    /// When the noted place is saved: once scrolling has been quiet for `settle`, and not within `minInterval` of the
    /// last save; while scrolling goes on, `maxDelay` after the place was first noted at the latest.
    var flushDue: Date {
        let quiet = max(lastEventAt.addingTimeInterval(Self.settle), lastFlushAt.addingTimeInterval(Self.minInterval))
        return min(quiet, firstPendingAt.addingTimeInterval(Self.maxDelay))
    }
}

/// The table of contents. Search filters it; the open chapter is marked.
private struct NovelChaptersSheet: View {
    let chapters: [NovelChapter]
    let current: Int
    let select: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    /// Every line, with its title worked out once: a web novel can have thousands of chapters.
    @State private var lines: [Line] = []
    /// The lines matching the search, worked out shortly after typing stops; nil shows all.
    @State private var matches: [Line]?

    private struct Line: Identifiable {
        var index: Int
        var title: String
        var id: Int { index }
    }

    private var shown: [Line] { matches ?? lines }

    init(chapters: [NovelChapter], current: Int, select: @escaping (Int) -> Void) {
        self.chapters = chapters
        self.current = current
        self.select = select
        _lines = State(initialValue: chapters.enumerated().map { Line(index: $0.offset, title: $0.element.displayTitle(index: $0.offset)) })
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(shown) { item in
                    Button {
                        select(item.index)
                        dismiss()
                    } label: {
                        HStack {
                            Text(item.title)
                                .foregroundStyle(item.index == current ? Theme.accent : .primary)
                                .lineLimit(2)
                            Spacer()
                            if item.index == current {
                                Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .id(item.index)
                    .accessibilityAddTraits(item.index == current ? .isSelected : [])
                    .listRowBackground(Theme.groupedRow)
                }
                .themedList()
                .onAppear { proxy.scrollTo(current, anchor: .center) }
            }
            .searchable(text: $query, prompt: "Search chapters")
            .task(id: query) {
                let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !term.isEmpty else { matches = nil; return }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                matches = lines.filter { $0.title.localizedCaseInsensitiveContains(term) }
            }
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// The novel reader's Reading sheet, laid out like the manga reader's: Pages or Scroll tiles, brightness, Theme & Colors
/// (a tile per theme and Customize), a card with font, size, spacing and keep screen on, then the chapter buttons.
/// Customize swaps the sheet for LNReader's theme controls: page and text colour, and saving or deleting the pair as a
/// theme of its own. Every control applies at once, so the text behind the sheet changes. Settings apply to all novels.
struct NovelReadingSheet: View {
    @Binding var settings: NovelReaderSettings
    @Binding var brightness: Double
    @Binding var keepAwake: Bool
    var previousTitle: String?
    var nextTitle: String?
    var openPrevious: () -> Void = {}
    var openNext: () -> Void = {}
    var showChapters: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 760
    /// Customize is on show in place of the reading controls.
    @State private var customizing = false

    private var corner: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    /// The grabber above the content: 8 above, 5 tall, 10 below.
    private static let grabberHeight: CGFloat = 23

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Theme.readerTrack)
                .frame(width: 36, height: 5)
                .padding(.top, 8)
                .padding(.bottom, 10)
                .accessibilityHidden(true)
            // The sheet is as tall as its content; on a short screen the system caps it and the content scrolls.
            ScrollView {
                Group {
                    if customizing { customizePanel } else { readingPanel }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 + Self.grabberHeight }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .animation(.easeInOut(duration: 0.2), value: customizing)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("novel-reading-sheet")
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(32)
        .presentationBackground { Theme.readerSheetFill.background(.ultraThinMaterial) }
        .preferredColorScheme(.dark)
    }

    private var readingPanel: some View {
        VStack(spacing: 18) {
            header
            turnTiles
            brightnessRow
            themeSection
            card
            chapterRow
            footnote("Applies to all novels")
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Theme.readerFootnote)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var doneButton: some View {
        Button { dismiss() } label: {
            Text("Done")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 4)
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var header: some View {
        HStack {
            Text("Reading")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()
            doneButton
        }
        .frame(height: 44)
    }

    private var turnTiles: some View {
        HStack(spacing: 8) {
            tile(paged: true, symbol: "book", title: "Pages", label: "Turn pages")
            tile(paged: false, symbol: "scroll", title: "Scroll", label: "Scroll")
        }
    }

    private func tile(paged: Bool, symbol: String, title: String, label: String) -> some View {
        let selected = settings.paged == paged
        return Button {
            settings.paged = paged
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 22))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(selected ? Color.white : Theme.readerSubtitle)
            .frame(maxWidth: .infinity)
            .frame(height: 76)
            .background(selected ? Theme.readerTileSelected : Theme.readerTile, in: corner)
            .overlay { corner.strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 1.5) }
            .contentShape(corner)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var brightnessRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "sun.min")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.readerFootnote)
                .accessibilityHidden(true)
            Slider(value: $brightness, in: 0.2...1) { Text("Brightness") }
                .tint(Theme.accent)
            Image(systemName: "sun.max")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white)
                .accessibilityHidden(true)
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            fontRow
            hairline
            cardRow("Size") { sizeStepper }
            hairline
            cardRow("Spacing") {
                segmented(NovelSpacing.allCases, selection: $settings.spacing) { $0.label } accessibility: { "\($0.label) spacing" }
            }
            hairline
            cardRow("Keep screen on") {
                Toggle(isOn: $keepAwake) { Text("Keep screen on") }
                    .labelsHidden()
                    .tint(Theme.accent)
            }
        }
        .background(Theme.readerTile, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func cardRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(.white)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            control()
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
    }

    /// "Font", then a circle per typeface with "Aa" set in it and its name below, so each choice shows how it reads.
    private var fontRow: some View {
        HStack(spacing: 12) {
            Text("Font")
                .font(.system(size: 16))
                .foregroundStyle(.white)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            HStack(spacing: 14) {
                ForEach(NovelFont.allCases) { font in
                    fontChoice(font)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func fontChoice(_ font: NovelFont) -> some View {
        let selected = settings.font == font
        return Button {
            settings.font = font
        } label: {
            VStack(spacing: 5) {
                Text("Aa")
                    .font(sampleFont(font, size: 20, weight: selected ? .semibold : .regular))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(selected ? Theme.readerTileSelected : Theme.readerSegmentTrack, in: Circle())
                    .overlay { Circle().strokeBorder(selected ? Theme.accent : Theme.readerTrack, lineWidth: selected ? 2 : 1) }
                Text(font.label)
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.white : Theme.readerSubtitle)
                    .lineLimit(1)
                    .fixedSize()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(font.label) font")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var hairline: some View {
        Rectangle()
            .fill(Theme.readerTrack)
            .frame(height: 0.5)
            .padding(.leading, 14)
    }

    // MARK: Theme & Colors

    /// "Theme & Colors": a tile per preset and saved theme, the page colour with "Aa" in the text colour, then Customize.
    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Theme & Colors")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.readerSubtitle)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 12) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                    ForEach(NovelTheme.allCases) { preset in
                        themeTile(preset.colors, label: preset.label)
                    }
                    ForEach(settings.savedThemes, id: \.self) { saved in
                        themeTile(saved, label: settings.themeLabel(for: saved))
                    }
                }
                Rectangle()
                    .fill(Theme.readerTrack)
                    .frame(height: 0.5)
                Button { customizing = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "gearshape.fill").font(.system(size: 15))
                        Text("Customize").font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Theme.readerTileSelected, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Customize colors")
            }
            .padding(12)
            .background(Theme.readerTile, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func themeTile(_ colors: NovelColors, label: String) -> some View {
        let selected = settings.colors == colors
        let tile = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            settings.choose(colors)
        } label: {
            VStack(spacing: 1) {
                Text("Aa")
                    .font(sampleFont(size: 20, weight: selected ? .semibold : .regular))
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .opacity(0.8)
            }
            .foregroundStyle(Color(novelHex: colors.text))
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(Color(novelHex: colors.background), in: tile)
            .overlay { tile.strokeBorder(.white.opacity(0.15), lineWidth: 1) }
            .overlay { tile.strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 2.5) }
            .contentShape(tile)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) theme")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    /// The reader's font in SwiftUI, for "Aa" and the preview.
    private func sampleFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        sampleFont(settings.font, size: size, weight: weight)
    }

    /// A typeface in SwiftUI, for its "Aa" in the Font row.
    private func sampleFont(_ font: NovelFont, size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch font {
        case .serif: .system(size: size, weight: weight, design: .serif)
        case .sans: .system(size: size, weight: weight)
        case .charter: .custom("Charter", size: size).weight(weight)
        }
    }

    // MARK: Customize

    /// LNReader's Theme settings: the colours on show as a preview, Background and Text colour, and Save custom theme
    /// (for colours that are neither a preset nor saved) or Delete custom theme (for a saved one).
    private var customizePanel: some View {
        VStack(spacing: 18) {
            customizeHeader
            preview
            VStack(spacing: 0) {
                colorRow("Background", hex: settings.colors.background) { settings.setBackground($0) }
                hairline
                colorRow("Text", hex: settings.colors.text) { settings.setText($0) }
            }
            .background(Theme.readerTile, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            themeButton
            footnote(settings.isSavedTheme || settings.canSaveTheme
                ? "Saved themes join the presets under Theme & Colors. Applies to all novels."
                : "Pick a background or text color to start a theme of your own. Applies to all novels.")
        }
    }

    private var customizeHeader: some View {
        ZStack {
            Text("Customize")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
            HStack {
                Button { customizing = false } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                        Text("Back").font(.system(size: 17))
                    }
                    .foregroundStyle(Theme.accent)
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to reading settings")
                Spacer()
                doneButton
            }
        }
        .frame(height: 44)
    }

    /// A few lines in the colours and font on show, with a link, so a change reads before the sheet closes.
    private var preview: some View {
        let colors = settings.colors
        return VStack(alignment: .leading, spacing: 6) {
            Text(settings.themeLabel(for: colors))
                .font(sampleFont(size: 13, weight: .semibold))
                .opacity(0.6)
            Text("The lanterns along the river had burned low by the time she reached the bridge.")
                .font(sampleFont(size: 17))
                .fixedSize(horizontal: false, vertical: true)
            Text("A link looks like this")
                .font(sampleFont(size: 15))
                .underline()
                .foregroundStyle(Color(novelHex: colors.link))
        }
        .foregroundStyle(Color(novelHex: colors.text))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(novelHex: colors.background), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.15), lineWidth: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview, \(settings.themeLabel(for: colors)) theme")
    }

    /// A colour, its hex as LNReader shows it, and the system colour picker.
    private func colorRow(_ title: String, hex: String, set: @escaping (String) -> Void) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(.white)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Text(hex)
                .font(.system(size: 14, weight: .medium).monospaced())
                .foregroundStyle(Theme.readerSubtitle)
                .accessibilityHidden(true)
            ColorPicker(selection: Binding(
                get: { Color(novelHex: hex) },
                set: { set("#" + ReaderBackground.hex($0)) }
            ), supportsOpacity: false) { Text("\(title) color") }
            .labelsHidden()
            // The picker's own label names it; a second accessibilityLabel made VoiceOver say it twice.
            .accessibilityValue(hex)
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
    }

    /// Save custom theme, Delete custom theme, or nothing to do for a preset, as in LNReader.
    @ViewBuilder private var themeButton: some View {
        if settings.isSavedTheme {
            Button { settings.deleteTheme() } label: {
                chapterLabel {
                    Label("Delete theme", systemImage: "trash").foregroundStyle(Theme.destructiveFixed)
                }
            }
            .buttonStyle(.plain)
        } else if settings.canSaveTheme {
            Button { settings.saveTheme() } label: {
                chapterLabel { Label("Save as theme", systemImage: "plus") }
            }
            .buttonStyle(.plain)
        }
    }

    private func segmented<Value: Hashable>(
        _ options: [Value], selection: Binding<Value>, label: @escaping (Value) -> String, accessibility: @escaping (Value) -> String
    ) -> some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { choice in
                let selected = selection.wrappedValue == choice
                Button {
                    selection.wrappedValue = choice
                } label: {
                    Text(label(choice))
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(selected ? Theme.readerTrack : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibility(choice))
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(Theme.readerSegmentTrack, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var sizeStepper: some View {
        HStack(spacing: 4) {
            Button {
                settings.size = max(NovelReaderSettings.sizeRange.lowerBound, settings.size - 1)
            } label: {
                Image(systemName: "textformat.size.smaller").frame(width: 40, height: 36).contentShape(Rectangle())
            }
            .disabled(settings.size <= NovelReaderSettings.sizeRange.lowerBound)
            .accessibilityLabel("Smaller text")
            Text("\(settings.size) pt")
                .font(.system(size: 14, weight: .medium).monospacedDigit())
                .frame(minWidth: 44)
                .accessibilityLabel("Text size \(settings.size) points")
            Button {
                settings.size = min(NovelReaderSettings.sizeRange.upperBound, settings.size + 1)
            } label: {
                Image(systemName: "textformat.size.larger").frame(width: 40, height: 36).contentShape(Rectangle())
            }
            .disabled(settings.size >= NovelReaderSettings.sizeRange.upperBound)
            .accessibilityLabel("Larger text")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    /// "‹ Previous" · "All chapters" · "Next ›", like the manga sheet. An end with no neighbor is dimmed.
    private var chapterRow: some View {
        GeometryReader { geo in
            let side = max(0, (geo.size.width - 16) / 3.3)
            HStack(spacing: 8) {
                chapterButton(previousTitle, placeholder: "Previous", leading: true, action: openPrevious)
                    .frame(width: side)
                Button(action: showChapters) {
                    chapterLabel { Text("All chapters") }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                chapterButton(nextTitle, placeholder: "Next", leading: false, action: openNext)
                    .frame(width: side)
            }
        }
        .frame(height: 48)
    }

    private func chapterButton(_ title: String?, placeholder: String, leading: Bool, action: @escaping () -> Void) -> some View {
        Button {
            if title != nil { action() }
        } label: {
            chapterLabel {
                HStack(spacing: 4) {
                    if leading { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)) }
                    Text(placeholder).lineLimit(1).minimumScaleFactor(0.8)
                    if !leading { Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)) }
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(title == nil)
        .opacity(title == nil ? 0.4 : 1)
        .accessibilityLabel(leading ? "Previous chapter" : "Next chapter")
        .accessibilityValue(title ?? "None")
    }

    private func chapterLabel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(Theme.readerTile, in: corner)
            .contentShape(corner)
    }
}

extension Color {
    /// "#RRGGBB" from the novel themes.
    init(novelHex hex: String) {
        let value = Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanUInt64(representation: .hexadecimal) ?? 0
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
