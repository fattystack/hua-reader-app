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
    @Environment(Trackers.self) private var tracking
    @Environment(\.displayScale) private var displayScale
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
    @State private var seekToken = 0
    @State private var chrome = false
    @State private var showDisplay = false
    @State private var preloadPixel: CGFloat = 0
    @State private var ready = false
    @State private var readingID: UUID?
    @State private var edge: ChapterEdge?
    @State private var chapterPresented = true
    @State private var chapterMotion = ChapterMotion.forward
    @State private var notedFinish = false
    @State private var chapterCache = ChapterLinkCache()
    @Query private var library: [ComicRecord]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ReaderTapHint.seenKey) private var tapHintSeen = false

    init(comic: ComicRecord) {
        _comic = Bindable(wrappedValue: comic)
        _settings = State(initialValue: ReaderSessionSettings.load(from: .standard, scope: comic.id.uuidString))
    }

    private var current: ComicRecord {
        let id = readingID ?? comic.id
        return library.first { $0.id == id } ?? comic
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

    private var sequence: ChapterLinkSequence { chapterCache.sequence(for: chapterLinks) }

    private var transitionModel: ChapterTransitionModel {
        ChapterCatalog.model(currentTitle: current.title, sequence: sequence, currentID: current.id.uuidString, tracked: true)
    }

    var body: some View {
        GeometryReader { geo in
            // Screen-sized decode with 1.5x headroom for zoom; ImageIO downsamples.
            let maxPixel = min(4096, max(geo.size.width, geo.size.height) * displayScale * 1.5)
            ZStack {
                background.color.ignoresSafeArea()
                if failed {
                    missing
                } else if pages.isEmpty || geo.size.width < 1 {
                    ProgressView()
                        .tint(background.foreground)
                        .accessibilityLabel("Opening comic")
                } else {
                    reader(maxPixel: maxPixel, size: geo.size)
                        .chapterArrival(presented: chapterPresented, motion: chapterMotion, vertical: current.mode == .vertical, rtl: current.mode == .rtl)
                        .onAppear { preloadPixel = maxPixel; preload() }
                        .ignoresSafeArea()
                    Color.black.opacity(1 - display.brightness)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    if chrome {
                        chromeOverlay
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
                mode: Binding(get: { current.mode }, set: { current.mode = $0; try? modelContext.save() }),
                modeScope: "this comic",
                backgroundRaw: readerOverrideBinding($settings, scope: current.id.uuidString, keyPath: \.background, fallback: backgroundRaw),
                brightness: readerOverrideBinding($settings, scope: current.id.uuidString, keyPath: \.brightness, fallback: brightness),
                keepAwake: readerOverrideBinding($settings, scope: current.id.uuidString, keyPath: \.keepAwake, fallback: keepAwake),
                spreads: readerOverrideBinding($settings, scope: current.id.uuidString, keyPath: \.spreads, fallback: spreads),
                nightLight: readerOverrideBinding($settings, scope: current.id.uuidString, keyPath: \.nightLight, fallback: nightLight),
                warmth: readerOverrideBinding($settings, scope: current.id.uuidString, keyPath: \.warmth, fallback: warmth),
                bookmarks: current.bookmarks,
                jump: { goTo($0); showDisplay = false },
                pageBookmarked: current.bookmarks.contains(page),
                toggleBookmark: {
                    current.bookmarks = Bookmarks.toggled(current.bookmarks, page: page)
                    try? modelContext.save()
                },
                onPreviousChapter: { if let previousChapter { openChapter(previousChapter.id, motion: .backward) } },
                onNextChapter: { if let nextChapter { openChapter(nextChapter.id, motion: .forward) } },
                previousChapterEnabled: previousChapter != nil,
                nextChapterEnabled: nextChapter != nil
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
                try? modelContext.save()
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
            try? modelContext.save()
        }
    }

    private var display: ReaderDisplaySettings {
        settings.display(
            background: backgroundRaw, brightness: brightness, keepAwake: keepAwake, spreads: spreads,
            nightLight: nightLight, warmth: warmth
        )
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
                .buttonStyle(.borderedProminent)
        }
        .foregroundStyle(background.foreground)
        .padding(32)
    }

    private var pagePill: some View {
        ReaderPagePill(page: page, count: pages.count, incognito: incognito, title: edge == nil ? nil : "Chapter end")
    }

    private var previousChapter: ReaderChapterLink? { sequence.previous(of: current.id.uuidString) }
    private var nextChapter: ReaderChapterLink? { sequence.next(of: current.id.uuidString) }

    private var chromeOverlay: some View {
        let edgeNote = ChapterCatalog.subtitle(
            currentTitle: current.title, sequence: sequence, currentID: current.id.uuidString, edge: edge
        )
        let series = current.seriesName.flatMap { $0.isEmpty || $0 == current.title ? nil : $0 }
        return VStack(spacing: 10) {
            ReaderTopBar(
                title: current.title,
                subtitle: edgeNote ?? series,
                incognito: incognito,
                backSymbol: "chevron.backward",
                backLabel: "Back to library",
                onBack: { dismiss() },
                onSettings: { showDisplay = true }
            )
            .modifier(ChapterJumpActions(
                previous: previousChapter.map { link in { openChapter(link.id, motion: .backward) } },
                next: nextChapter.map { link in { openChapter(link.id, motion: .forward) } }
            ))
            Spacer()
            ReaderBottomBar(page: page, count: pages.count, rtl: current.mode == .rtl, goTo: goTo)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .environment(\.colorScheme, .dark)
        .tint(.accentColor)
    }

    private func goTo(_ newPage: Int) {
        edge = nil
        page = newPage
        seekToken += 1
    }

    @ViewBuilder
    private func reader(maxPixel: CGFloat, size: CGSize) -> some View {
        let urls = pages.compactMap { LibraryFiles.pageURL(id: current.id, file: $0.file) }
        if urls.count != pages.count {
            missing
        } else if current.mode == .vertical {
            VerticalReader(
                pages: pages,
                urls: urls,
                page: $page,
                seekToken: seekToken,
                background: background.color,
                nightLight: display.nightLight,
                warmth: display.warmth,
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
                maxPixel: maxPixel,
                background: background.uiColor,
                nightLightOpacity: NightLight.opacity(enabled: display.nightLight, warmth: display.warmth),
                nightLightMultiplies: NightLight.usesMultiply(reduceTransparency: reduceTransparency),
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
        guard let next = library.first(where: { $0.id == uuid }) ?? (uuid == comic.id ? comic : nil) else { return }
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            chapterMotion = motion
            chapterPresented = false
            edge = nil
            readingID = uuid
            settings = ReaderSessionSettings.load(from: .standard, scope: next.id.uuidString)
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
        guard preloadPixel > 0, current.mode != .vertical else { return }
        let neighbors = PageList.neighborIndices(around: page, count: pages.count)
        let urls = neighbors.compactMap { LibraryFiles.pageURL(id: current.id, file: pages[$0].file) }
        PageImageCache.shared.preload(urls, maxPixel: preloadPixel)
    }
}

