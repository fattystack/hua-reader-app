import ReaderCore
import SwiftData
import SwiftUI

struct ReaderView: View {
    @Bindable var comic: ComicRecord
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.displayScale) private var displayScale
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true

    @State private var pages: [StoredPage] = []
    @State private var failed = false
    @State private var page = 0
    @State private var seekToken = 0
    @State private var chrome = false
    @State private var ready = false

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let maxPixel = min(8192, max(geo.size.width, geo.size.height) * displayScale * 4)
                ZStack {
                    Color.black.ignoresSafeArea()
                    if failed {
                        missing
                    } else if pages.isEmpty {
                        ProgressView()
                            .tint(.white)
                            .accessibilityLabel("Opening comic")
                    } else {
                        reader(maxPixel: maxPixel)
                            .ignoresSafeArea()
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
        .sheet(isPresented: $chrome) {
            ReaderSettingsSheet(
                title: comic.title,
                pageCount: pages.count,
                page: $page,
                mode: modeBinding,
                onSeek: { seekToken += 1 }
            )
            .presentationDetents([.height(340), .medium])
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
        .onDisappear { try? modelContext.save() }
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
                .foregroundStyle(.white.opacity(0.8))
            Button("Back to library") { dismiss() }
                .buttonStyle(.borderedProminent)
        }
        .foregroundStyle(.white)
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
    private func reader(maxPixel: CGFloat) -> some View {
        let urls = pages.compactMap { LibraryFiles.pageURL(id: comic.id, file: $0.file) }
        if urls.count != pages.count {
            missing
        } else if comic.mode == .vertical {
            VerticalReader(
                pages: pages,
                urls: urls,
                page: $page,
                seekToken: seekToken,
                maxPixel: maxPixel,
                onCenterTap: { chrome.toggle() }
            )
        } else {
            PagedReader(
                urls: urls,
                rtl: comic.mode == .rtl,
                maxPixel: maxPixel,
                page: $page,
                onCenterTap: { chrome.toggle() }
            )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Page \(page + 1) of \(pages.count)")
                .accessibilityAddTraits(.adjustable)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment:
                        page = min(page + 1, pages.count - 1)
                    case .decrement:
                        page = max(page - 1, 0)
                    default:
                        break
                    }
                }
                .accessibilityAction(named: Text("Reader settings")) { chrome = true }
                .onKeyPress(.leftArrow) {
                    turn(visualDelta: -1)
                    return .handled
                }
                .onKeyPress(.rightArrow) {
                    turn(visualDelta: 1)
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

    private func turn(visualDelta: Int) {
        let count = pages.count
        guard count > 0 else { return }
        let visual = comic.mode == .rtl ? (count - 1 - page) : page
        let nextVisual = visual + visualDelta
        guard nextVisual >= 0, nextVisual < count else { return }
        page = comic.mode == .rtl ? (count - 1 - nextVisual) : nextVisual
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
        let neighbors = PageList.neighborIndices(around: page, count: pages.count)
        let urls = neighbors.compactMap { LibraryFiles.pageURL(id: comic.id, file: pages[$0].file) }
        PageImageCache.shared.preload(urls, maxPixel: 4096)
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
