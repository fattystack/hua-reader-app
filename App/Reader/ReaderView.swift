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
    @Environment(\.displayScale) private var displayScale
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage("readerBackground") private var backgroundRaw = ReaderBackground.black.rawValue
    @AppStorage("readerBrightness") private var brightness = 1.0
    @AppStorage("readerKeepAwake") private var keepAwake = true

    @State private var pages: [StoredPage] = []
    @State private var failed = false
    @State private var page = 0
    @State private var seekToken = 0
    @State private var chrome = false
    @State private var preloadPixel: CGFloat = 0
    @State private var ready = false
    @AppStorage("readerSpreads") private var spreads = true

    var body: some View {
        NavigationStack {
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
                        if !chrome {
                            pagePill
                        }
                    }
                }
            }
            .navigationTitle(comic.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Library", systemImage: "chevron.backward") { dismiss() }
                        .accessibilityLabel("Back to library")
                }
            }
            .toolbar(chrome ? .visible : .hidden, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        }
        .statusBarHidden(!chrome)
        .task { load() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = keepAwake }
        .onChange(of: keepAwake) { _, newValue in UIApplication.shared.isIdleTimerDisabled = newValue }
        .sheet(isPresented: $chrome) {
            ReaderSettingsSheet(
                title: comic.title,
                pageCount: pages.count,
                page: $page,
                mode: modeBinding,
                onSeek: { seekToken += 1 }
            )
            .presentationDetents([.medium, .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            .presentationDragIndicator(.visible)
        }
        .modifier(PageHaptic(enabled: hapticsEnabled && ready, page: page))
        .onChange(of: page) { _, newValue in
            guard ready, !pages.isEmpty else { return }
            let clamped = min(max(0, newValue), pages.count - 1)
            comic.lastPage = clamped
            comic.lastReadAt = .now
            try? modelContext.save()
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
            Text("\(page + 1) / \(max(pages.count, 1))")
                .font(.caption.monospacedDigit())
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.bottom, 10)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
                .accessibilityAction(named: Text("Reader settings")) { chrome = true }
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

    private var modeBinding: Binding<ReadingMode> {
        Binding(
            get: { comic.mode },
            set: { newValue in
                comic.mode = newValue
                try? modelContext.save()
            }
        )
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
            comic.lastPage = clamped
            comic.lastReadAt = .now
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

struct ReaderSettingsSheet: View {
    let title: String
    let pageCount: Int
    @Binding var page: Int
    @Binding var mode: ReadingMode
    var onSeek: () -> Void
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage("readerBackground") private var backgroundRaw = ReaderBackground.black.rawValue
    @AppStorage("readerBrightness") private var brightness = 1.0
    @AppStorage("readerKeepAwake") private var keepAwake = true
    @AppStorage("readerSpreads") private var spreads = true

    var body: some View {
        NavigationStack {
            List {
                if pageCount > 1 {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Page \(page + 1) of \(pageCount)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Slider(
                                value: Binding(
                                    get: { Double(page) },
                                    set: { newValue in
                                        page = Int(newValue.rounded())
                                        onSeek()
                                    }
                                ),
                                in: 0...Double(pageCount - 1),
                                step: 1
                            ) {
                                Text("Page")
                            }
                            .accessibilityValue("Page \(page + 1) of \(pageCount)")
                            .environment(\.layoutDirection, mode == .rtl ? .rightToLeft : .leftToRight)
                        }
                    }
                }
                Section("Display") {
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
                }
                Section("Reading mode") {
                    ForEach(ReadingMode.allCases) { item in
                        Button {
                            mode = item
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.label)
                                    Text(item.hint)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if mode == item {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .accessibilityLabel("\(item.label), \(item.hint)")
                        .accessibilityAddTraits(mode == item ? .isSelected : [])
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.selection, trigger: mode) { _, _ in hapticsEnabled }
        }
    }
}
