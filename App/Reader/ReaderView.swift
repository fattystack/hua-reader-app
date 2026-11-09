import ReaderCore
import SwiftData
import SwiftUI

/// The color around the pages: wherever a page doesn't fill the screen, like the margin of a printed book.
enum ReaderBackground: String, CaseIterable, Identifiable {
    case black, gray, white, custom

    /// The reader's own color for Custom, as "RRGGBB".
    static let customColorKey = "readerCustomBackground"
    static let defaultCustomHex = "F4ECD8"

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var color: Color { Color(uiColor) }
    var uiColor: UIColor {
        switch self {
        case .black: .black
        case .gray: UIColor(white: 0.4, alpha: 1)
        case .white: .white
        case .custom: Self.customUIColor
        }
    }
    /// Spinners and text on the background: dark on a light color, light on a dark one.
    var foreground: Color {
        var white: CGFloat = 0
        uiColor.getWhite(&white, alpha: nil)
        return white > 0.6 ? .black : .white
    }

    static var customUIColor: UIColor {
        uiColor(hex: UserDefaults.standard.string(forKey: customColorKey) ?? defaultCustomHex) ?? .black
    }

    static func uiColor(hex: String) -> UIColor? {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return UIColor(
            red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1
        )
    }

    static func hex(_ color: Color) -> String {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: nil)
        let byte = { (part: CGFloat) in Int((min(max(part, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    /// Reads and writes the Custom color, for a ColorPicker.
    static func customBinding(_ hex: Binding<String>) -> Binding<Color> {
        Binding(
            get: { Color(uiColor(hex: hex.wrappedValue) ?? .black) },
            set: { hex.wrappedValue = ReaderBackground.hex($0) }
        )
    }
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
    /// Read so the pages redraw when the Custom color changes.
    @AppStorage(ReaderBackground.customColorKey) private var customBackground = ReaderBackground.defaultCustomHex
    /// Not `@AppStorage`: the slider moves it many times a second, and only the dimming should redraw for that.
    private let brightness = ReaderBrightness.shared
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
    /// The page turned to, not yet on the record. Changing a record wakes every query in the app, so the Library and
    /// History behind the reader redraw, which stalled the page turn. Written with `writeProgress`.
    @State private var heldProgress: HeldProgress?
    /// Bookmark taps not yet on the record. A tap changes only this and the bookmark button, never the record or
    /// anything this view reads: changing a record wakes every query in the app, and redrawing the reader redraws its
    /// pages. The taps are written on a chapter change, when the reader closes and when the app leaves the foreground.
    @State private var bookmarkHold = BookmarkHold()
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
    @State private var records = ComicRecordIndex()
    /// The open chapter's series, or just the chapter when it has none: the chapter list and the chapter switch only
    /// ever need those. A query of the whole library would refetch it on every save made while reading.
    @Query private var library: [ComicRecord]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ReaderTapHint.seenKey) private var tapHintSeen = false
    @AppStorage(PageLayoutSettings.cropBordersKey) private var cropDefault = false
    @AppStorage(ReaderScale.key) private var scaleRaw = ReaderScale.fitScreen.rawValue
    @AppStorage(PageJoin.enabledKey) private var joinPages = true

    private struct HeldProgress {
        let chapterID: UUID
        let page: Int
    }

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

    /// A dictionary lookup: `current` is read over a hundred times as the settings sheet opens, and scanning a long
    /// series for it each time cost tens of milliseconds at a thousand chapters.
    private func record(_ id: UUID) -> ComicRecord? {
        records.record(id, in: library) ?? (id == comic.id ? comic : nil)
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
                    ReaderDimming(brightness: brightness)
                    if chrome {
                        chromeOverlay(safeArea: geo.safeAreaInsets, size: geo.size)
                            .transition(.opacity)
                    } else {
                        pagePill(size: geo.size)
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
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = display.keepAwake
            brightness.reload()
        }
        .onChange(of: display.keepAwake) { _, newValue in UIApplication.shared.isIdleTimerDisabled = newValue }
        .sheet(isPresented: $showDisplay) {
            ReaderSettingsSheet(
                mode: Binding(get: { current.mode }, set: setMode),
                brightness: brightness.binding,
                scale: readerEnumBinding(
                    readerOverrideBinding($settings, scope: scope, keyPath: \.scale, fallback: scaleRaw), fallback: ReaderScale.fitScreen
                ),
                background: readerEnumBinding(
                    readerOverrideBinding($settings, scope: scope, keyPath: \.background, fallback: backgroundRaw), fallback: ReaderBackground.black
                ),
                cropBorders: readerOverrideBinding($settings, scope: scope, keyPath: \.cropBorders, fallback: cropDefault),
                appScheme: colorScheme,
                scopeTitle: seriesTitle ?? current.title,
                bookmarks: bookmarkHold.shown(chapterID: current.id, saved: current.bookmarks),
                jump: { goTo($0); showDisplay = false },
                chapters: sequence.ordered,
                currentChapterID: current.id.uuidString,
                openChapter: { link, motion in openChapter(link.id, motion: motion) }
            )
        }
        .sensoryFeedback(.selection, trigger: current.mode) { _, _ in hapticsEnabled }
        .modifier(PageHaptic(enabled: hapticsEnabled && ready, page: page))
        .onChange(of: page) { _, newValue in
            guard ready, !pages.isEmpty, edge == nil else { return }
            let clamped = min(max(0, newValue), pages.count - 1)
            if Privacy.recordsProgress {
                // Changing the record, and saving it, tells every open query (the Library and History behind the reader)
                // to redraw, so a page turn only holds the page. It goes on the record once the pages settle, on a chapter
                // change, when the reader closes and when the app leaves the foreground.
                heldProgress = HeldProgress(chapterID: current.id, page: clamped)
                pendingSave?.cancel()
                pendingSave = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    if writeProgress() { try? modelContext.save() }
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
            brightness.save()
            pendingSave?.cancel()
            writeProgress()
            writeBookmarks()
            try? modelContext.save()
        }
        // Leaving the app skips onDisappear, and a force quit from the app switcher would lose what is held back.
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            brightness.save()
            pendingSave?.cancel()
            writeProgress()
            writeBookmarks()
            try? modelContext.save()
        }
        .fullScreenReader()
    }

    /// Scale, background and crop borders are the series' choices over the More > Reader defaults.
    /// Brightness and night light are app-wide.
    private var display: ReaderDisplaySettings {
        settings.sheetChoices.display(
            // The dimming reads `brightness` itself; reading it here would redraw the whole reader on every slider step.
            background: backgroundRaw, brightness: 1, keepAwake: keepAwake, spreads: spreads,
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

    private var background: ReaderBackground {
        _ = customBackground
        return ReaderBackground(rawValue: display.background) ?? .black
    }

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

    private func pagePill(size: CGSize) -> some View {
        ReaderPagePill(
            page: page, count: pages.count, incognito: incognito, title: edge == nil ? pageCounter(size) : "Chapter end"
        )
    }

    /// Paged reading shows every source page on screen: "5–6 / 25" on a page a source cut in pieces or on a spread,
    /// so a swipe that moves two pages says so. The total stays the source page count while joins are found.
    /// Vertical reading keeps the source page.
    private func pageCounter(_ size: CGSize) -> String? {
        guard !current.mode.isVertical, !pages.isEmpty else { return nil }
        return PageSlots(groups: displayGroups, perSlot: perSlot(size)).position(of: page).label
    }

    private var previousChapter: ReaderChapterLink? { sequence.previous(of: current.id.uuidString) }
    private var nextChapter: ReaderChapterLink? { sequence.next(of: current.id.uuidString) }

    /// The full-width top bar under the status bar and the floating control pill 34pt above the bottom edge.
    /// The series is the title and the chapter sits under it; a chapter edge replaces the chapter line.
    /// Only the top and bottom safe areas are covered; in landscape the controls stay off the notch side.
    private func chromeOverlay(safeArea: EdgeInsets, size: CGSize) -> some View {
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
                    counter: pageCounter(size),
                    bookmark: ReaderBookmarkButton(hold: bookmarkHold, chapterID: current.id, saved: current.bookmarks, page: page),
                    goTo: goTo,
                    previousChapter: previousChapter.map { link in { openChapter(link.id, motion: .backward) } },
                    nextChapter: nextChapter.map { link in { openChapter(link.id, motion: .forward) } },
                    onSettings: { showDisplay = true }
                )
                .readerBottomBarPlacement(safeArea: safeArea)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .tint(Theme.accent)
    }

    /// Puts the held taps onto the records of the chapters they were made on, which may no longer be the open one.
    /// Returns whether a record changed; the caller saves.
    @discardableResult
    private func writeBookmarks() -> Bool {
        let written = bookmarkHold.take { record($0)?.bookmarks }
        for (id, pages) in written { record(id)?.bookmarks = pages }
        return !written.isEmpty
    }

    /// Puts the held page on the record of the chapter it was turned in, which may no longer be the open one.
    /// Returns whether a record changed; the caller saves.
    @discardableResult
    private func writeProgress() -> Bool {
        guard let held = heldProgress else { return false }
        heldProgress = nil
        guard Privacy.recordsProgress, let record = record(held.chapterID) else { return false }
        record.lastPage = held.page
        record.lastReadAt = .now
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
            // A new strip for each chapter, so it opens on the chapter's saved page instead of reporting where the last
            // chapter's strip was scrolled to.
            .id(current.id)
        } else {
            PagedReader(
                urls: urls,
                groups: displayGroups,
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

    /// The pages paged reading shows: a page a source cut into pieces is one page again, unless More > Reader turns
    /// that off. Page numbers stay the comic's own.
    private var displayGroups: [Range<Int>] {
        joinPages ? PageJoin.groups(pages.map { page -> PixelSize? in page.pixelSize }) : PageJoin.single(count: pages.count)
    }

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
            let slots = PageSlots(groups: displayGroups, perSlot: perSlot)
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
            let slots = PageSlots(groups: displayGroups, perSlot: perSlot)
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
        // The page and the taps belong to the chapter being left. Saved here, since `load` below skips its save when the
        // next chapter fails to open.
        pendingSave?.cancel()
        let wroteProgress = writeProgress()
        if writeBookmarks() || wroteProgress { try? modelContext.save() }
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
        // The end is written now; a page held from before it would only overwrite it.
        heldProgress = nil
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

    /// The pages on screen around this one, joined the way the pager shows them, so the decode it asks for is ready.
    private func preload() {
        guard let preloadBox, !current.mode.isVertical, !pages.isEmpty else { return }
        let groups = displayGroups
        let here = PageSlots(groups: groups, perSlot: 1).group(of: page)
        let id = current.id
        let shown = PageList.neighborIndices(around: here, count: groups.count).compactMap { index -> [URL]? in
            let files = groups[index].compactMap { LibraryFiles.pageURL(id: id, file: pages[$0].file) }
            return files.count == groups[index].count ? files : nil
        }
        PageImageCache.shared.preload(pages: shown, box: preloadBox, crop: display.cropBorders)
    }
}


/// The reader's records by id, built once per answer of its query rather than searched on every read. The answer is
/// told apart by its count and its first and last records, which a save while reading leaves alone. A record that is
/// missing or deleted builds it again once, which catches a record swapped in the middle at the same count.
final class ComicRecordIndex {
    private struct Signature: Equatable {
        let count: Int
        let first: PersistentIdentifier?
        let last: PersistentIdentifier?
    }

    private var signature: Signature?
    private var byID: [UUID: ComicRecord] = [:]
    /// The id that missed since the last build, so a record that isn't there doesn't rebuild on every read.
    private var missed: UUID?

    func record(_ id: UUID, in library: [ComicRecord]) -> ComicRecord? {
        let current = Signature(count: library.count, first: library.first?.persistentModelID, last: library.last?.persistentModelID)
        if current != signature { rebuild(library, signature: current) }
        if let found = byID[id], !found.isDeleted { return found }
        guard missed != id else { return nil }
        rebuild(library, signature: current)
        missed = id
        return byID[id].flatMap { $0.isDeleted ? nil : $0 }
    }

    private func rebuild(_ library: [ComicRecord], signature: Signature) {
        self.signature = signature
        byID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        missed = nil
    }
}
