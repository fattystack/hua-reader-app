import ReaderCore
import SwiftData
import SwiftUI

enum ReaderBackground: String, CaseIterable, Identifiable {
    case black, gray, white

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .black: .black
        case .gray: Color(white: 0.4)
        case .white: .white
        }
    }
    var uiColor: UIColor { UIColor(color) }
    var foreground: Color { self == .white ? .black : .white }
}

struct ReaderView: View {
    @Bindable var comic: ComicRecord
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(Trackers.self) private var tracking
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage(ReaderDisplaySettings.backgroundKey) private var backgroundRaw = ReaderBackground.black.rawValue
    @AppStorage(ReaderDisplaySettings.brightnessKey) private var brightness = 1.0
    @AppStorage(ReaderDisplaySettings.keepAwakeKey) private var keepAwake = true
    @AppStorage(ReaderDisplaySettings.spreadsKey) private var spreads = true
    @AppStorage(NightLight.enabledKey) private var nightLight = false
    @AppStorage(NightLight.warmthKey) private var warmth = NightLight.defaultWarmth
    /// Display overrides for this comic. Nil fields use the Settings defaults.
    @State private var settings: ReaderSessionSettings
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var pages: [StoredPage] = []
    @AppStorage(Privacy.incognitoKey) private var incognito = false
    @State private var failed = false
    @State private var page = 0
    /// The progress save waiting for page turns to settle; see `.onChange(of: page)`.
    @State private var pendingSave: Task<Void, Never>?
    /// Bookmark taps not yet on the record. A tap changes only this, never the record: changing a record wakes every
    /// query in the app, and the Library and History behind the reader redraw for it. The taps are written once,
    /// when they stop, on a chapter change, when the reader closes and when the app leaves the foreground.
    @State private var pendingBookmarks: PendingBookmarks?
    @State private var bookmarkSave: Task<Void, Never>?
    @State private var seekToken = 0
    @State private var chrome = false
    @State private var showDisplay = false
    @State private var preloadBox: DecodeBox?
    @State private var ready = false
    @State private var readingID: UUID?
    @State private var edge: ChapterEdge?
    @State private var chapterPresented = true
    @State private var chapterMotion = ChapterMotion.forward
    @State private var notedFinish = false
    @State private var chapterCache = ChapterLinkCache()
    /// The open chapter's series, or just the chapter when it has none: the chapter list and the chapter switch only
    /// ever need those. A query of the whole library would refetch it on every save made while reading.
    @Query private var library: [ComicRecord]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ReaderTapHint.seenKey) private var tapHintSeen = false
    @AppStorage(PageLayoutSettings.cropBordersKey) private var cropDefault = false
    @AppStorage(ReaderScale.key) private var scaleRaw = ReaderScale.fitScreen.rawValue

    init(comic: ComicRecord) {
        _comic = Bindable(wrappedValue: comic)
        _settings = State(initialValue: ReaderSessionSettings.load(from: .standard, scope: Self.scope(comic)))
        let id = comic.id
        if let series = comic.seriesName, !series.isEmpty {
            let name: String? = series
            _library = Query(filter: #Predicate<ComicRecord> { $0.seriesName == name })
        } else {
            _library = Query(filter: #Predicate<ComicRecord> { $0.id == id })
        }
    }

    private var current: ComicRecord {
        record(readingID ?? comic.id) ?? comic
    }

    private func record(_ id: UUID) -> ComicRecord? {
        library.first { $0.id == id } ?? (id == comic.id ? comic : nil)
    }

    /// The open chapter's bookmarks, with the taps not yet written.
    private var bookmarks: [Int] {
        let current = self.current
        return PendingBookmarks.shown(pendingBookmarks, chapterID: current.id, saved: current.bookmarks)
    }

    /// Mode, scale, background and crop are kept per series; a comic with no series keeps its own.
    private static func scope(_ comic: ComicRecord) -> String {
        ReaderSessionSettings.libraryScope(series: comic.seriesName, comicID: comic.id)
    }

    private var scope: String { Self.scope(current) }

    private var seriesTitle: String? {
        current.seriesName.flatMap { $0.isEmpty ? nil : $0 }
    }

    private var chapterLinks: [ReaderChapterLink] {
        let series = current.seriesName
        let siblings: [ComicRecord]
        if let series, !series.isEmpty {
            let group = library.filter { $0.seriesName == series }
            siblings = group.isEmpty ? [current] : group
        } else {
            siblings = [current]
        }
        let sorted = naturalSort(siblings) { $0.title }
        return sorted.map { item in
            ReaderChapterLink(
                id: item.id.uuidString,
                title: item.title,
                pageCount: item.pageCount,
                dateText: nil,
                downloaded: true,
                coverURL: LibraryFiles.pageURL(id: item.id, file: item.coverFileName)
            )
        }
    }

    private var sequence: ChapterLinkSequence {
        let current = self.current
        // Siblings come and go with the library's size; titles and page counts don't change while reading.
        return chapterCache.sequence(key: "\(current.id)|\(current.seriesName ?? "")|\(library.count)") { chapterLinks }
    }

    private var transitionModel: ChapterTransitionModel {
        ChapterCatalog.model(currentTitle: current.title, sequence: sequence, currentID: current.id.uuidString, tracked: true)
    }

    var body: some View {
        GeometryReader { geo in
            // Each page decodes at the size it is drawn; zooming past 1x decodes again at the zoom size.
            let box = pageBox(geo.size)
            ZStack {
                background.color.ignoresSafeArea()
                if failed {
                    missing
                } else if pages.isEmpty || geo.size.width < 1 {
                    ProgressView()
                        .tint(background.foreground)
                        .accessibilityLabel("Opening comic")
                } else {
                    reader(box: box, size: geo.size)
                        .chapterArrival(presented: chapterPresented, motion: chapterMotion, vertical: current.mode.isVertical, rtl: current.mode == .rtl)
                        .onAppear { preloadBox = box; preload() }
                        .onChange(of: box) { _, new in preloadBox = new; preload() }
                        .ignoresSafeArea()
                    Color.black.opacity(1 - display.brightness)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    if chrome {
                        chromeOverlay(safeArea: geo.safeAreaInsets)
                            .transition(.opacity)
                    } else {
                        pagePill
                    }
                    if !tapHintSeen {
                        ReaderTapZoneHint(mode: current.mode) { tapHintSeen = true }
                            .transition(.opacity)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: chrome)
            .animation(.easeInOut(duration: 0.2), value: tapHintSeen)
        }
        .statusBarHidden(!chrome)
        .task { load() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = display.keepAwake }
        .onChange(of: display.keepAwake) { _, newValue in UIApplication.shared.isIdleTimerDisabled = newValue }
        .sheet(isPresented: $showDisplay) {
            ReaderSettingsSheet(
                mode: Binding(get: { current.mode }, set: setMode),
                brightness: $brightness,
                scale: readerEnumBinding(
                    readerOverrideBinding($settings, scope: scope, keyPath: \.scale, fallback: scaleRaw), fallback: ReaderScale.fitScreen
                ),
                background: readerEnumBinding(
                    readerOverrideBinding($settings, scope: scope, keyPath: \.background, fallback: backgroundRaw), fallback: ReaderBackground.black
                ),
                cropBorders: readerOverrideBinding($settings, scope: scope, keyPath: \.cropBorders, fallback: cropDefault),
                appScheme: colorScheme,
                scopeTitle: seriesTitle ?? current.title,
                bookmarks: bookmarks,
                jump: { goTo($0); showDisplay = false },
                chapters: sequence.ordered,
                currentChapterID: current.id.uuidString,
                previousChapter: previousChapter,
                nextChapter: nextChapter,
                openChapter: { link, motion in openChapter(link.id, motion: motion) }
            )
        }
        .sensoryFeedback(.selection, trigger: current.mode) { _, _ in hapticsEnabled }
        .modifier(PageHaptic(enabled: hapticsEnabled && ready, page: page))
        .onChange(of: page) { _, newValue in
            guard ready, !pages.isEmpty, edge == nil else { return }
            let clamped = min(max(0, newValue), pages.count - 1)
            if Privacy.recordsProgress {
                current.lastPage = clamped
                current.lastReadAt = .now
                // Saving tells every open query (the Library and History behind the reader) to redraw, so a page turn
                // only marks the record; it is written once the pages settle, and when the reader closes.
                pendingSave?.cancel()
                pendingSave = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    try? modelContext.save()
                }
                if clamped == pages.count - 1 {
                    notedFinish = true
                    recordChapterFinished()
                }
            }
            preload()
        }
        .onChange(of: edge) { _, newValue in
            if newValue == .next { markFinished() }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            pendingSave?.cancel()
            writeBookmarks()
            try? modelContext.save()
        }
        // Leaving the app skips onDisappear, and a force quit from the app switcher would lose what is held back.
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            pendingSave?.cancel()
            writeBookmarks()
            try? modelContext.save()
        }
        .fullScreenReader()
    }

    /// Scale, background and crop borders are the series' choices over the More > Reader defaults, which
    /// "More settings" edits too. Brightness is the app-wide value.
    private var display: ReaderDisplaySettings {
        settings.sheetChoices.display(
            background: backgroundRaw, brightness: brightness, keepAwake: keepAwake, spreads: spreads,
            nightLight: nightLight, warmth: warmth, scale: scaleRaw, cropBorders: cropDefault
        )
    }

    /// The reading mode is kept for the whole series, so every chapter opens the way this one reads.
    private func setMode(_ picked: ReadingMode) {
        if let series = seriesTitle {
            for item in library where item.seriesName == series { item.mode = picked }
        }
        current.mode = picked
        try? modelContext.save()
    }

    private var background: ReaderBackground { ReaderBackground(rawValue: display.background) ?? .black }

    private var missing: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
            Text("Can’t open this comic")
                .font(.title3.weight(.semibold))
            Text("This comic’s files are missing. Try deleting and re-importing it.")
                .font(.body)
                .multilineTextAlignment(.center)
                .opacity(0.8)
            Button("Back to library") { dismiss() }
                .accentButton()
        }
        .foregroundStyle(background.foreground)
        .padding(32)
    }

    private var pagePill: some View {
        ReaderPagePill(page: page, count: pages.count, incognito: incognito, title: edge == nil ? nil : "Chapter end")
    }

    private var previousChapter: ReaderChapterLink? { sequence.previous(of: current.id.uuidString) }
    private var nextChapter: ReaderChapterLink? { sequence.next(of: current.id.uuidString) }

    /// The full-width top bar under the status bar and the floating control pill 34pt above the bottom edge.
    /// The series is the title and the chapter sits under it; a chapter edge replaces the chapter line.
    /// Only the top and bottom safe areas are covered; in landscape the controls stay off the notch side.
    private func chromeOverlay(safeArea: EdgeInsets) -> some View {
        let edgeNote = ChapterCatalog.subtitle(
            currentTitle: current.title, sequence: sequence, currentID: current.id.uuidString, edge: edge
        )
        let series = seriesTitle.flatMap { $0 == current.title ? nil : $0 }
        return VStack(spacing: 0) {
            ReaderTopBar(
                title: series ?? current.title,
                subtitle: edgeNote ?? series.map { _ in ChapterNavigation.displayTitle(current.title) },
                incognito: incognito,
                backSymbol: "chevron.backward",
                backLabel: "Back to library",
                safeArea: safeArea,
                onBack: { dismiss() }
            )
            .modifier(ChapterJumpActions(
                previous: previousChapter.map { link in { openChapter(link.id, motion: .backward) } },
                next: nextChapter.map { link in { openChapter(link.id, motion: .forward) } }
            ))
            Spacer()
            if !showDisplay {
                ReaderBottomBar(
                    page: page,
                    count: pages.count,
                    rtl: current.mode == .rtl,
                    bookmarked: bookmarks.contains(page),
                    toggleBookmark: toggleBookmark,
                    goTo: goTo,
                    previousChapter: previousChapter.map { link in { openChapter(link.id, motion: .backward) } },
                    nextChapter: nextChapter.map { link in { openChapter(link.id, motion: .forward) } },
                    onSettings: { showDisplay = true }
                )
                .padding(.horizontal, 20)
                .padding(.leading, safeArea.leading)
                .padding(.trailing, safeArea.trailing)
                .padding(.bottom, 34)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .tint(Theme.accent)
    }

    /// Shows the change at once and writes it once the taps stop; see `pendingBookmarks`.
    private func toggleBookmark() {
        let chapter = current
        // Taps held for another chapter go to it first; a chapter change normally writes them already.
        if let pendingBookmarks, pendingBookmarks.chapterID != chapter.id { writeBookmarks() }
        pendingBookmarks = PendingBookmarks.toggled(pendingBookmarks, chapterID: chapter.id, saved: chapter.bookmarks, page: page)
        bookmarkSave?.cancel()
        bookmarkSave = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            if writeBookmarks() { try? modelContext.save() }
        }
    }

    /// Puts the taps not yet written onto the record of the chapter they were made on, which may no longer be the
    /// open one. Returns whether the record changed; the caller saves.
    @discardableResult
    private func writeBookmarks() -> Bool {
        bookmarkSave?.cancel()
        bookmarkSave = nil
        guard let pending = pendingBookmarks else { return false }
        pendingBookmarks = nil
        guard let chapter = record(pending.chapterID), let pages = pending.write(over: chapter.bookmarks) else { return false }
        chapter.bookmarks = pages
        return true
    }

    private func goTo(_ newPage: Int) {
        edge = nil
        page = newPage
        seekToken += 1
    }

    @ViewBuilder
    private func reader(box: DecodeBox, size: CGSize) -> some View {
        let urls = pages.compactMap { LibraryFiles.pageURL(id: current.id, file: $0.file) }
        if urls.count != pages.count {
            missing
        } else if current.mode.isVertical {
            VerticalReader(
                pages: pages,
                urls: urls,
                page: $page,
                seekToken: seekToken,
                background: background.color,
                nightLight: display.nightLight,
                warmth: display.warmth,
                paged: current.mode == .verticalPaged,
                onCenterTap: { chrome.toggle() },
                chapterEnd: transitionModel,
                onNextChapter: {
                    // The pull reached the chapter end. A top-bar jump does not come through here.
                    markFinished()
                    if let nextChapter { openChapter(nextChapter.id, motion: .forward) }
                }
            )
        } else {
            PagedReader(
                urls: urls,
                rtl: current.mode == .rtl,
                perSlot: perSlot(size),
                box: box,
                background: background.uiColor,
                nightLightOpacity: NightLight.opacity(enabled: display.nightLight, warmth: display.warmth),
                nightLightMultiplies: NightLight.usesMultiply(reduceTransparency: reduceTransparency),
                scale: display.readerScale,
                crop: display.cropBorders,
                page: $page,
                onCenterTap: { chrome.toggle() },
                showsPrevious: previousChapter != nil,
                showsNext: true,
                transition: transitionModel,
                edge: $edge,
                onCommit: commit
            )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(edge == nil ? "Page \(page + 1) of \(pages.count)" : "Chapter end")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: stepPaged(forward: true, perSlot: perSlot(size))
                    case .decrement: stepPaged(forward: false, perSlot: perSlot(size))
                    default: break
                    }
                }
                .accessibilityAction(named: Text("Show controls")) { chrome = true }
                .onKeyPress(.leftArrow) {
                    turn(visualDelta: -1, perSlot: perSlot(size))
                    return .handled
                }
                .onKeyPress(.rightArrow) {
                    turn(visualDelta: 1, perSlot: perSlot(size))
                    return .handled
                }
                .focusable()
        }
    }

    private func perSlot(_ size: CGSize) -> Int { readerPerSlot(spreads: display.spreads, size: size) }

    private func pageBox(_ size: CGSize) -> DecodeBox {
        DecodeBox.paged(
            width: Double(size.width), height: Double(size.height), displayScale: Double(displayScale),
            perSlot: perSlot(size), scale: display.readerScale, crop: display.cropBorders
        )
    }

    private func turn(visualDelta: Int, perSlot: Int) {
        let forward = (current.mode == .rtl) == (visualDelta < 0)
        stepPaged(forward: forward, perSlot: perSlot)
    }

    private func stepPaged(forward: Bool, perSlot: Int) {
        if forward {
            if edge == .next {
                if let nextChapter { openChapter(nextChapter.id, motion: .forward) }
                return
            }
            if edge == .previous {
                edge = nil
                return
            }
            let slots = PageSlots(count: pages.count, perSlot: perSlot)
            let slot = slots.slot(of: page)
            if slot + 1 < slots.slotCount {
                goTo(slots.settledPage(slot: slot + 1))
            } else {
                edge = .next
            }
        } else {
            if edge == .previous {
                if let previousChapter { openChapter(previousChapter.id, motion: .backward) }
                return
            }
            if edge == .next {
                edge = nil
                return
            }
            let slots = PageSlots(count: pages.count, perSlot: perSlot)
            let slot = slots.slot(of: page)
            if slot > 0 {
                goTo(slots.settledPage(slot: slot - 1))
            } else if previousChapter != nil {
                edge = .previous
            }
        }
    }

    private func commit(_ side: ChapterEdge) {
        switch side {
        case .next: if let nextChapter { openChapter(nextChapter.id, motion: .forward) }
        case .previous: if let previousChapter { openChapter(previousChapter.id, motion: .backward) }
        }
    }

    /// The existing manifest load, aimed at whichever chapter is current.
    private func load(_ comic: ComicRecord? = nil) {
        let comic = comic ?? current
        do {
            let manifest = try LibraryFiles.readManifest(id: comic.id)
            guard !manifest.pages.isEmpty else {
                failed = true
                return
            }
            failed = false
            notedFinish = false
            pages = manifest.pages
            let clamped = min(max(0, comic.lastPage), manifest.pages.count - 1)
            page = clamped
            if Privacy.recordsProgress {
                comic.lastPage = clamped
                comic.lastReadAt = .now
            }
            if comic.pageCount != manifest.pages.count {
                comic.pageCount = manifest.pages.count
            }
            try? modelContext.save()
            ready = true
            preload()
        } catch {
            failed = true
        }
    }

    private func openChapter(_ id: String, motion: ChapterMotion) {
        guard let uuid = UUID(uuidString: id), uuid != current.id else { return }
        guard let next = record(uuid) else { return }
        // The taps belong to the chapter being left. Saved here, since `load` below skips its save when the next
        // chapter fails to open.
        if writeBookmarks() { try? modelContext.save() }
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            chapterMotion = motion
            chapterPresented = false
            edge = nil
            readingID = uuid
            settings = ReaderSessionSettings.load(from: .standard, scope: Self.scope(next))
            load(next)
            seekToken += 1
        }
        DispatchQueue.main.async {
            withAnimation(ChapterMotionStyle.animation(reduceMotion: reduceMotion)) {
                chapterPresented = true
            }
        }
    }

    /// Last page, the transition card, or a vertical pull past the end. A chevron keeps the page the reader was on.
    private func markFinished() {
        guard Privacy.recordsProgress, !pages.isEmpty, !notedFinish else { return }
        notedFinish = true
        let comic = current
        let last = pages.count - 1
        comic.lastPage = last
        comic.lastReadAt = .now
        try? modelContext.save()
        recordChapterFinished()
    }

    private func recordChapterFinished() {
        let comic = current
        Task { await tracking.recordFinished(title: comic.title, series: comic.seriesName ?? comic.title) }
    }

    private func preload() {
        guard let preloadBox, !current.mode.isVertical else { return }
        let neighbors = PageList.neighborIndices(around: page, count: pages.count)
        let urls = neighbors.compactMap { LibraryFiles.pageURL(id: current.id, file: pages[$0].file) }
        PageImageCache.shared.preload(urls, box: preloadBox, crop: display.cropBorders)
    }
}

