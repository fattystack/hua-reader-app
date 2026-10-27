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
    @Environment(TrackingController.self) private var tracking
    @Environment(\.displayScale) private var displayScale
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage("readerBackground") private var backgroundRaw = ReaderBackground.black.rawValue
    @AppStorage("readerBrightness") private var brightness = 1.0
    @AppStorage("readerKeepAwake") private var keepAwake = true

    @State private var pages: [StoredPage] = []
    @AppStorage(Privacy.incognitoKey) private var incognito = false
    @State private var failed = false
    @State private var page = 0
    @State private var seekToken = 0
    @State private var chrome = false
    @State private var showDisplay = false
    @State private var preloadPixel: CGFloat = 0
    @State private var ready = false
    @AppStorage("readerSpreads") private var spreads = true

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
                    Color.black.opacity(1 - brightness)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    if chrome {
                        chromeOverlay(perSlot: perSlot(geo.size))
                            .transition(.opacity)
                    } else {
                        pagePill
                    }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: chrome)
        }
        .statusBarHidden(!chrome)
        .task { load() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = keepAwake }
        .onChange(of: keepAwake) { _, newValue in UIApplication.shared.isIdleTimerDisabled = newValue }
        .sheet(isPresented: $showDisplay) {
            ReaderSettingsSheet(bookmarks: comic.bookmarks) { goTo($0); showDisplay = false }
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

    private var background: ReaderBackground { ReaderBackground(rawValue: backgroundRaw) ?? .black }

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
        VStack {
            Spacer()
            HStack(spacing: 4) {
                if incognito { Image(systemName: "eye.slash").accessibilityLabel("Incognito") }
                Text("\(page + 1) / \(max(pages.count, 1))")
            }
                .font(.caption.monospacedDigit())
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.bottom, 10)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func chromeOverlay(perSlot: Int) -> some View {
        let rtl = comic.mode == .rtl
        let slots = PageSlots(count: pages.count, perSlot: perSlot)
        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.backward")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .chromeGlass(Circle())
                .accessibilityLabel("Back to library")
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
                Button {
                    comic.bookmarks = Bookmarks.toggled(comic.bookmarks, page: page)
                    try? modelContext.save()
                } label: {
                    Image(systemName: marked ? "bookmark.fill" : "bookmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(marked ? Color.accentColor : .primary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .chromeGlass(Circle())
                .accessibilityLabel(marked ? "Remove bookmark" : "Add bookmark")
                .sensoryFeedback(.selection, trigger: marked) { _, _ in hapticsEnabled }
            }
            Spacer()
            if pages.count > 1 {
                HStack(spacing: 10) {
                    stepButton("backward.end.fill", "Previous page", disabled: page == 0) {
                        goTo(slots.settledPage(slot: max(slots.slot(of: page) - 1, 0)))
                    }
                    HStack(spacing: 12) {
                        Text("\(page + 1)").font(.caption.monospacedDigit())
                        Slider(
                            value: Binding(
                                get: { Double(page) },
                                set: { goTo(Int($0.rounded())) }
                            ),
                            in: 0...Double(pages.count - 1),
                            step: 1
                        ) { Text("Page") }
                        .accessibilityValue("Page \(page + 1) of \(pages.count)")
                        Text("\(pages.count)").font(.caption.monospacedDigit())
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .chromeGlass(Capsule())
                    stepButton("forward.end.fill", "Next page", disabled: page >= pages.count - 1) {
                        goTo(slots.settledPage(slot: min(slots.slot(of: page) + 1, slots.slotCount - 1)))
                    }
                }
                // Right-to-left flips the slider and the step buttons so they match the page turn direction.
                .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            }
            modeBar
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .environment(\.colorScheme, .dark)
        .tint(.accentColor)
    }

    private func stepButton(_ symbol: String, _ label: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .chromeGlass(Circle())
        .disabled(disabled)
        .accessibilityLabel(label)
    }

    private var modeBar: some View {
        HStack(spacing: 0) {
            ForEach(ReadingMode.allCases) { item in
                Button { comic.mode = item; try? modelContext.save() } label: {
                    Image(systemName: item.symbol)
                        .font(.title3)
                        .foregroundStyle(comic.mode == item ? Color.accentColor : .primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.label), \(item.hint)")
                .accessibilityAddTraits(comic.mode == item ? .isSelected : [])
            }
            Button { showDisplay = true } label: {
                Image(systemName: "sun.max")
                    .font(.title3)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Display settings")
        }
        .chromeGlass(Capsule())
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
                onCenterTap: { chrome.toggle() }
            )
        } else {
            PagedReader(
                urls: urls,
                rtl: comic.mode == .rtl,
                perSlot: perSlot(size),
                maxPixel: maxPixel,
                background: background.uiColor,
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

    private func perSlot(_ size: CGSize) -> Int {
        spreads && UIDevice.current.userInterfaceIdiom == .pad && size.width > size.height ? 2 : 1
    }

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

private struct PageHaptic: ViewModifier {
    var enabled: Bool
    var page: Int

    func body(content: Content) -> some View {
        if enabled {
            content.sensoryFeedback(.impact(weight: .light, intensity: 0.45), trigger: page)
        } else {
            content
        }
    }
}

private extension ReadingMode {
    var symbol: String {
        switch self {
        case .ltr: "text.justify.left"
        case .rtl: "text.justify.right"
        case .vertical: "iphone"
        }
    }
}

private extension View {
    /// Liquid Glass on iOS 26+, a material below.
    @ViewBuilder
    func chromeGlass<S: Shape>(_ shape: S) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }
}

struct ReaderSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("readerBackground") private var backgroundRaw = ReaderBackground.black.rawValue
    @AppStorage("readerBrightness") private var brightness = 1.0
    @AppStorage("readerKeepAwake") private var keepAwake = true
    @AppStorage("readerSpreads") private var spreads = true
    var bookmarks: [Int] = []
    var jump: (Int) -> Void = { _ in }

    var body: some View {
        NavigationStack {
            List {
                HStack {
                    Image(systemName: "sun.min").accessibilityHidden(true)
                    Slider(value: $brightness, in: 0.2...1) { Text("Brightness") }
                    Image(systemName: "sun.max").accessibilityHidden(true)
                }
                Picker("Background", selection: $backgroundRaw) {
                    ForEach(ReaderBackground.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Toggle("Keep screen on", isOn: $keepAwake)
                if UIDevice.current.userInterfaceIdiom == .pad {
                    Toggle("Two-page spreads in landscape", isOn: $spreads)
                }
                if !bookmarks.isEmpty {
                    Section("Bookmarks") {
                        ForEach(bookmarks, id: \.self) { index in
                            Button("Page \(index + 1)") { jump(index) }
                        }
                    }
                }
            }
            .navigationTitle("Display")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
