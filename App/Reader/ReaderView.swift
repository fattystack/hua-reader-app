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
    @AppStorage(ReaderTapHint.seenKey) private var tapHintSeen = false

    init(comic: ComicRecord) {
        _comic = Bindable(wrappedValue: comic)
        _settings = State(initialValue: ReaderSessionSettings.load(from: .standard, scope: comic.id.uuidString))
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
                        .onAppear { preloadPixel = maxPixel; preload() }
                        .ignoresSafeArea()
                    Color.black.opacity(1 - display.brightness)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    if chrome {
                        chromeOverlay(perSlot: perSlot(geo.size))
                            .transition(.opacity)
                    } else {
                        pagePill
                    }
                    if !tapHintSeen {
                        ReaderTapZoneHint(mode: comic.mode) { tapHintSeen = true }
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
                mode: Binding(get: { comic.mode }, set: { comic.mode = $0; try? modelContext.save() }),
                modeScope: "this comic",
                backgroundRaw: readerOverrideBinding($settings, scope: comic.id.uuidString, keyPath: \.background, fallback: backgroundRaw),
                brightness: readerOverrideBinding($settings, scope: comic.id.uuidString, keyPath: \.brightness, fallback: brightness),
                keepAwake: readerOverrideBinding($settings, scope: comic.id.uuidString, keyPath: \.keepAwake, fallback: keepAwake),
                spreads: readerOverrideBinding($settings, scope: comic.id.uuidString, keyPath: \.spreads, fallback: spreads),
                nightLight: readerOverrideBinding($settings, scope: comic.id.uuidString, keyPath: \.nightLight, fallback: nightLight),
                warmth: readerOverrideBinding($settings, scope: comic.id.uuidString, keyPath: \.warmth, fallback: warmth),
                bookmarks: comic.bookmarks,
                jump: { goTo($0); showDisplay = false }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sensoryFeedback(.selection, trigger: comic.mode) { _, _ in hapticsEnabled }
        .modifier(PageHaptic(enabled: hapticsEnabled && ready, page: page))
        .onChange(of: page) { _, newValue in
            guard ready, !pages.isEmpty else { return }
            let clamped = min(max(0, newValue), pages.count - 1)
            if Privacy.recordsProgress {
                comic.lastPage = clamped
                comic.lastReadAt = .now
                try? modelContext.save()
                if clamped == pages.count - 1 {
                    Task { await tracking.recordFinished(title: comic.title, series: comic.seriesName ?? comic.title) }
                }
            }
            preload()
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

    private var pagePill: some View { ReaderPagePill(page: page, count: pages.count, incognito: incognito) }

    private func chromeOverlay(perSlot: Int) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ChromeIconButton(symbol: "chevron.backward", label: "Back to library") { dismiss() }
                let heading = ChapterSubtitle.make(title: comic.title, seriesName: comic.seriesName)
                VStack(spacing: 1) {
                    Label {
                        Text(heading.title)
                    } icon: {
                        if incognito { Image(systemName: "eye.slash").accessibilityLabel("Incognito") }
                    }
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    if let subtitle = heading.subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 44)
                .chromeGlass(Capsule())
                .accessibilityElement(children: .combine)
                let marked = comic.bookmarks.contains(page)
                ChromeIconButton(
                    symbol: marked ? "bookmark.fill" : "bookmark", label: marked ? "Remove bookmark" : "Add bookmark",
                    tint: marked ? Color.accentColor : .primary
                ) {
                    comic.bookmarks = Bookmarks.toggled(comic.bookmarks, page: page)
                    try? modelContext.save()
                }
                .sensoryFeedback(.selection, trigger: marked) { _, _ in hapticsEnabled }
            }
            Spacer()
            ReaderBottomBar(
                page: page, count: pages.count, perSlot: perSlot, rtl: comic.mode == .rtl, goTo: goTo
            ) { showDisplay = true }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .environment(\.colorScheme, .dark)
        .tint(.accentColor)
    }

    private func goTo(_ newPage: Int) {
        page = newPage
        seekToken += 1
    }

    @ViewBuilder
    private func reader(maxPixel: CGFloat, size: CGSize) -> some View {
        let urls = pages.compactMap { LibraryFiles.pageURL(id: comic.id, file: $0.file) }
        if urls.count != pages.count {
            missing
        } else if comic.mode == .vertical {
            VerticalReader(
                pages: pages,
                urls: urls,
                page: $page,
                seekToken: seekToken,
                background: background.color,
                nightLight: display.nightLight,
                warmth: display.warmth,
                onCenterTap: { chrome.toggle() }
            )
        } else {
            PagedReader(
                urls: urls,
                rtl: comic.mode == .rtl,
                perSlot: perSlot(size),
                maxPixel: maxPixel,
                background: background.uiColor,
                nightLightOpacity: NightLight.opacity(enabled: display.nightLight, warmth: display.warmth),
                nightLightMultiplies: NightLight.usesMultiply(reduceTransparency: reduceTransparency),
                page: $page,
                onCenterTap: { chrome.toggle() }
            )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Page \(page + 1) of \(pages.count)")
                .accessibilityAdjustableAction { direction in
                    let slots = PageSlots(count: pages.count, perSlot: perSlot(size))
                    let slot = slots.slot(of: page)
                    switch direction {
                    case .increment:
                        page = slots.settledPage(slot: min(slot + 1, slots.slotCount - 1))
                    case .decrement:
                        page = slots.settledPage(slot: max(slot - 1, 0))
                    default:
                        break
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
        let slots = PageSlots(count: pages.count, perSlot: perSlot)
        let n = slots.slotCount
        guard n > 0 else { return }
        let slot = slots.slot(of: page)
        let visual = comic.mode == .rtl ? (n - 1 - slot) : slot
        let nextVisual = visual + visualDelta
        guard nextVisual >= 0, nextVisual < n else { return }
        page = slots.settledPage(slot: comic.mode == .rtl ? (n - 1 - nextVisual) : nextVisual)
    }

    private func load() {
        do {
            let manifest = try LibraryFiles.readManifest(id: comic.id)
            guard !manifest.pages.isEmpty else {
                failed = true
                return
            }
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

    private func preload() {
        guard preloadPixel > 0, comic.mode != .vertical else { return }
        let neighbors = PageList.neighborIndices(around: page, count: pages.count)
        let urls = neighbors.compactMap { LibraryFiles.pageURL(id: comic.id, file: pages[$0].file) }
        PageImageCache.shared.preload(urls, maxPixel: preloadPixel)
    }
}

