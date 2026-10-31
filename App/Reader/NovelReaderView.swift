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
                comic.novelLocation = location
                comic.lastReadAt = .now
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

/// The text reader. One chapter is on screen at a time; the Text & theme sheet restyles it in place.
/// Position is kept as a chapter and a fraction of it.
struct NovelBookReader: View {
    let load: @MainActor () async throws -> NovelBook
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ReaderDisplaySettings.keepAwakeKey) private var keepAwake = true
    @AppStorage(Privacy.incognitoKey) private var incognito = false

    @State private var book: NovelBook?
    @State private var failure: String?
    @State private var settings = NovelReaderSettings.load(from: .standard)
    @State private var controller = NovelPageController()
    @State private var chapter = 0
    @State private var progression = 0.0
    /// Where the chapter opens once its page script reports ready.
    @State private var pendingProgression = 0.0
    @State private var loadToken = 0
    @State private var chrome = false
    @State private var showText = false
    @State private var showChapters = false
    @State private var notedFinish = false

    private var theme: NovelTheme { settings.theme }
    private var background: Color { Color(novelHex: theme.background) }

    private var chapters: [NovelChapter] { book?.chapters ?? [] }

    private var nextTitle: String? {
        guard chapter + 1 < chapters.count else { return nil }
        return chapters[chapter + 1].displayTitle(index: chapter + 1)
    }

    private var timeLeft: String? {
        guard !chapters.isEmpty else { return nil }
        let manifest = NovelManifest(title: "", author: nil, language: nil, chapters: chapters)
        return NovelProgress.timeLeftText(characters: manifest.charactersLeft(from: NovelLocation(chapter: chapter, progression: progression)))
    }

    var body: some View {
        ZStack {
            background.ignoresSafeArea()
            if let failure {
                missing(failure)
            } else if let book, chapter < book.chapters.count {
                NovelWebView(
                    content: book.content, chapterPath: book.chapters[chapter].path, loadToken: loadToken,
                    paged: settings.paged, background: UIColor(background), controller: controller, onEvent: handle
                )
                if chrome {
                    chromeOverlay(book).transition(.opacity)
                } else {
                    ReaderPagePill(page: chapter, count: book.chapters.count, incognito: incognito)
                }
            } else {
                ProgressView()
                    .tint(theme.isDark ? Color.white : Color.black)
                    .accessibilityLabel("Opening novel")
            }
        }
        .animation(.easeInOut(duration: 0.2), value: chrome)
        .statusBarHidden(!chrome)
        .task { await start() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = keepAwake }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            book?.save()
        }
        .onChange(of: settings) { _, updated in
            updated.save(to: .standard)
            controller.apply(css: updated.css(), paged: updated.paged)
        }
        .sheet(isPresented: $showText) {
            NovelTextSheet(settings: $settings)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Color(.systemGroupedBackground))
        }
        .sheet(isPresented: $showChapters) {
            NovelChaptersSheet(chapters: chapters, current: chapter) { open($0, at: 0) }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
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
        .foregroundStyle(theme.isDark ? Color.white : Color.black)
        .padding(32)
    }

    private func chromeOverlay(_ book: NovelBook) -> some View {
        VStack(spacing: 10) {
            NovelTopBar(
                title: book.chapters[chapter].displayTitle(index: chapter),
                subtitle: book.title,
                incognito: incognito,
                onBack: { dismiss() },
                onChapters: { showChapters = true }
            )
            .modifier(ChapterJumpActions(
                previous: chapter > 0 ? { openPrevious() } : nil,
                next: chapter + 1 < book.chapters.count ? { openNext() } : nil
            ))
            Spacer()
            if !showText {
                NovelBottomBar(
                    progression: progression,
                    timeLeft: timeLeft,
                    seek: { controller.goTo($0) },
                    onText: { showText = true }
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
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
            progression = location.progression
            pendingProgression = location.progression
            notedFinish = false
            book = loaded
            loadToken += 1
        } catch {
            failure = error.localizedDescription
        }
    }

    private func handle(_ event: NovelPageEvent) {
        switch event {
        case .ready:
            controller.apply(css: settings.css(), paged: settings.paged)
            controller.setNext(title: nextTitle)
            controller.goTo(pendingProgression)
        case .progress(let value, let atEnd):
            progression = value
            record(value, atEnd: atEnd)
        case .tap(let x, _):
            if x < ReaderTapZones.menuStart {
                controller.page(forward: false)
            } else if x >= ReaderTapZones.menuEnd {
                controller.page(forward: true)
            } else {
                chrome.toggle()
            }
        case .edge(let forward):
            if forward {
                // A last chapter that fits on one screen never scrolls to its end; turning past it finishes the book.
                if chapter == chapters.count - 1 { record(1, atEnd: true) }
                openNext()
            } else {
                openPrevious()
            }
        case .next:
            openNext()
        case .link(let href):
            openLink(href)
        }
    }

    private func record(_ value: Double, atEnd: Bool) {
        guard Privacy.recordsProgress, let book, !chapters.isEmpty else { return }
        book.record(NovelLocation(chapter: chapter, progression: atEnd ? 1 : value))
        if atEnd, chapter == chapters.count - 1, !notedFinish {
            notedFinish = true
            book.save()
            book.finished()
        }
    }

    /// Shows chapter `index` from `progression` (1 opens at its end, for stepping back).
    private func open(_ index: Int, at progression: Double) {
        guard index >= 0, index < chapters.count else { return }
        if index == chapter {
            controller.goTo(progression)
            return
        }
        chapter = index
        self.progression = progression
        pendingProgression = progression
        if Privacy.recordsProgress { book?.record(NovelLocation(chapter: index, progression: progression)) }
        book?.save()
        loadToken += 1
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

/// Back, the chapter title with the book under it, and the chapter list.
private struct NovelTopBar: View {
    let title: String
    var subtitle: String?
    var incognito = false
    let onBack: () -> Void
    let onChapters: () -> Void

    var body: some View {
        ZStack {
            VStack(spacing: 1) {
                HStack(spacing: 4) {
                    if incognito {
                        Image(systemName: "eye.slash")
                            .font(.caption.weight(.semibold))
                            .accessibilityLabel("Incognito")
                    }
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.readerSubtitle)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 60)
            .frame(maxWidth: .infinity)

            HStack(spacing: 8) {
                ChromeIconButton(symbol: "chevron.backward", label: "Back to library", bar: true, action: onBack)
                Spacer(minLength: 0)
                ChromeIconButton(symbol: "list.bullet", label: "Chapters", bar: true, action: onChapters)
            }
        }
    }
}

/// Position in the chapter, the time left, and Aa for the Text & theme sheet.
private struct NovelBottomBar: View {
    let progression: Double
    let timeLeft: String?
    let seek: (Double) -> Void
    let onText: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Slider(
                value: Binding(get: { progression }, set: { seek($0) }),
                in: 0...1
            ) { Text("Position in chapter") }
            .accessibilityValue("\(Int((progression * 100).rounded())) percent")
            if let timeLeft {
                Text(timeLeft)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            Button(action: onText) {
                Text("Aa")
                    .font(.system(size: 17, weight: .semibold, design: .serif))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reader settings")
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity)
        .frame(height: 56)
        .chromeGlass(Capsule())
    }
}

/// The table of contents. Search filters it; the open chapter is marked.
private struct NovelChaptersSheet: View {
    let chapters: [NovelChapter]
    let current: Int
    let select: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private struct Line: Identifiable {
        var index: Int
        var chapter: NovelChapter
        var id: Int { index }
    }

    private var shown: [Line] {
        let all = chapters.enumerated().map { Line(index: $0.offset, chapter: $0.element) }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return all }
        return all.filter { $0.chapter.displayTitle(index: $0.index).localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        NavigationStack {
            List(shown) { item in
                Button {
                    select(item.index)
                    dismiss()
                } label: {
                    HStack {
                        Text(item.chapter.displayTitle(index: item.index))
                            .foregroundStyle(item.index == current ? Theme.accent : .primary)
                            .lineLimit(2)
                        Spacer()
                        if item.index == current {
                            Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(item.index == current ? .isSelected : [])
            }
            .searchable(text: $query, prompt: "Search chapters")
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// Themes, fonts, size, spacing and page turn. Edits apply at once, so the text behind the sheet changes.
struct NovelTextSheet: View {
    @Binding var settings: NovelReaderSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Text & theme").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.fontWeight(.semibold)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 12) {
                        ForEach(NovelTheme.allCases) { theme in themeCircle(theme) }
                    }
                    .frame(maxWidth: .infinity)
                    HStack(spacing: 10) {
                        ForEach(NovelFont.allCases) { font in fontTile(font) }
                    }
                    VStack(spacing: 0) {
                        sizeRow
                        divider
                        spacingRow
                        divider
                        pageTurnRow
                    }
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                    Text("Applies to all novels")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
    }

    private func themeCircle(_ theme: NovelTheme) -> some View {
        let selected = settings.theme == theme
        return Button {
            settings.theme = theme
        } label: {
            Text("Aa")
                .font(.system(size: 20, weight: .semibold, design: .serif))
                .foregroundStyle(Color(novelHex: theme.foreground))
                .frame(width: 56, height: 56)
                .background(Color(novelHex: theme.background), in: Circle())
                .overlay { Circle().strokeBorder(Color(.separator), lineWidth: 1) }
                .overlay { if selected { Circle().strokeBorder(Theme.accent, lineWidth: 2.5) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(theme.label) theme")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func fontTile(_ font: NovelFont) -> some View {
        let selected = settings.font == font
        return Button {
            settings.font = font
        } label: {
            VStack(spacing: 6) {
                Text("Aa").font(Self.preview(font)).frame(height: 32)
                Text(font.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
                    .strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityLabel("\(font.label) font")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private static func preview(_ font: NovelFont) -> Font {
        switch font {
        case .serif: .system(size: 24, design: .serif)
        case .sans: .system(size: 24)
        case .charter: .custom("Charter", size: 24)
        }
    }

    private var sizeRow: some View {
        HStack(spacing: 8) {
            Text("A").font(.system(size: 13, weight: .semibold)).accessibilityHidden(true)
            Button {
                settings.size = max(NovelReaderSettings.sizeRange.lowerBound, settings.size - 1)
            } label: {
                Image(systemName: "minus").frame(width: 44, height: 44)
            }
            .disabled(settings.size <= NovelReaderSettings.sizeRange.lowerBound)
            .accessibilityLabel("Smaller text")
            Text("\(settings.size) pt")
                .font(.callout.monospacedDigit())
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Text size \(settings.size) points")
            Button {
                settings.size = min(NovelReaderSettings.sizeRange.upperBound, settings.size + 1)
            } label: {
                Image(systemName: "plus").frame(width: 44, height: 44)
            }
            .disabled(settings.size >= NovelReaderSettings.sizeRange.upperBound)
            .accessibilityLabel("Larger text")
            Text("A").font(.system(size: 20, weight: .semibold)).accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
    }

    private var spacingRow: some View {
        HStack(spacing: 12) {
            Text("Spacing").font(.callout)
            Spacer(minLength: 8)
            Picker("Spacing", selection: $settings.spacing) {
                ForEach(NovelSpacing.allCases) { spacing in
                    Text(spacing.label).tag(spacing)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 220)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
    }

    private var pageTurnRow: some View {
        HStack(spacing: 12) {
            Text("Page turn").font(.callout)
            Spacer(minLength: 8)
            Picker("Page turn", selection: $settings.paged) {
                Text("Scroll").tag(false)
                Text("Pages").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 220)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
    }

    private var divider: some View {
        Rectangle().fill(Color(.separator)).frame(height: 0.5).padding(.leading, 16)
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
