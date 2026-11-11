import ReaderCore
import SwiftData
import SwiftUI

/// Series from an installed extension, kept in the Library as a SavedSeries (serverID nil, no download).
extension SavedSeries {
    var isExternal: Bool { externalPkg != nil }

    /// Where this entry opens; nil when it is not an external series or the stored copy cannot be read.
    var externalRoute: ExternalSeriesRoute? {
        guard let externalPkg, let externalSeries,
              var series = try? JSONDecoder().decode(ExternalSeries.self, from: externalSeries) else { return nil }
        // The address the entry is found by (`findExternal`), also when an older answer stored another one in the copy:
        // the series page, the refresh and the saved page all go by it.
        if !seriesID.isEmpty { series.url = seriesID }
        return ExternalSeriesRoute(pkg: externalPkg, source: externalSource, series: series)
    }

    static func externalKey(pkg: String, source: Int, url: String) -> String { "\(pkg)|\(source)|\(url)" }

    var externalKey: String? { externalPkg.map { Self.externalKey(pkg: $0, source: externalSource, url: seriesID) } }

    /// A new entry for an extension series, not yet inserted: no server, the package and the source inside it.
    static func newExternal(pkg: String, source: Int, url: String, title: String, thumbnailURL: String?) -> SavedSeries {
        let entry = SavedSeries(serverID: UUID(), seriesID: url, title: title, thumbnailURL: thumbnailURL)
        entry.serverID = nil
        entry.externalPkg = pkg
        entry.externalSource = source
        return entry
    }

    static func findExternal(_ context: ModelContext, pkg: String, source: Int, url: String) -> SavedSeries? {
        let all = (try? context.fetch(FetchDescriptor<SavedSeries>(predicate: #Predicate { $0.seriesID == url }))) ?? []
        return all.first { $0.externalPkg == pkg && $0.externalSource == source }
    }

    /// Saves the series to the Library, or brings back one that was removed; nothing is downloaded.
    @discardableResult
    static func addExternal(
        _ context: ModelContext, pkg: String, source: Int, series: ExternalSeries, chapterCount: Int = 0, categoryID: String? = nil
    ) -> SavedSeries {
        let entry = findExternal(context, pkg: pkg, source: source, url: series.url) ?? {
            let new = SavedSeries.newExternal(pkg: pkg, source: source, url: series.url, title: series.title, thumbnailURL: series.thumbnail_url)
            context.insert(new)
            return new
        }()
        entry.inLibrary = true
        entry.addedAt = .now
        entry.categoryID = categoryID
        entry.refreshExternal(series, chapterCount: chapterCount)
        try? context.save()
        return entry
    }

    /// Keeps the stored copy current: the source wants the latest memo back, and the Library shows the latest title and cover.
    /// `refreshed`: the Library refresh found it, with nobody looking, so chapters it adds are new (`setRefreshedChapterCount`).
    func refreshExternal(_ series: ExternalSeries, chapterCount: Int = 0, refreshed: Bool = false) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys // a memo is a dictionary; a stable order keeps an unchanged copy unchanged
        guard let data = try? encoder.encode(series) else { return }
        guard data != externalSeries || (chapterCount > 0 && chapterCount != self.chapterCount) else { return }
        externalSeries = data
        title = series.title
        thumbnailURL = series.thumbnail_url
        if refreshed {
            setRefreshedChapterCount(chapterCount)
        } else if chapterCount > 0 {
            self.chapterCount = chapterCount
        }
        alternativeTitles = SeriesDescription.parse(series.description, title: series.title).alternativeTitles
    }

    /// The chapter Start/Continue picks up from; nil before anything was read.
    var externalLastRead: LastReadChapter? {
        guard lastReadAt != nil, let title = lastChapterTitle else { return nil }
        return LastReadChapter(title: title, position: lastChapter, finished: lastProgression >= 1)
    }

    /// Which chapters are read, and the page of each one part way. Setting it writes only the half that changed.
    var externalChapterLog: ChapterReadLog {
        get { ChapterReadLog(storedRead: readChapterIDs, storedPages: chapterPagesData) }
        set {
            let read = newValue.storedRead
            if read != readChapterIDs { readChapterIDs = read }
            let pages = newValue.storedPages
            if pages != chapterPagesData { chapterPagesData = pages }
        }
    }

    /// The stored entry for an extension series, made outside the Library when there is none yet.
    private static func externalEntry(
        _ context: ModelContext, pkg: String, source: Int, series: ExternalSeries, chapterCount: Int
    ) -> SavedSeries {
        let entry = findExternal(context, pkg: pkg, source: source, url: series.url) ?? {
            let new = SavedSeries.newExternal(pkg: pkg, source: source, url: series.url, title: series.title, thumbnailURL: series.thumbnail_url)
            context.insert(new)
            return new
        }()
        if entry.externalSeries == nil { entry.refreshExternal(series, chapterCount: chapterCount) }
        if chapterCount > 0 { entry.chapterCount = chapterCount }
        // Reading or marking chapters: they are on screen.
        entry.markChaptersSeen()
        return entry
    }

    /// Notes the chapter and page being read so the series page continues there, and marks that one chapter read once
    /// its last page is reached; the chapters before it are left as they are. `chapterID` is nil for a chapter the
    /// source does not list (a downloaded copy shown while offline): only Continue and History are updated then.
    /// A series not in the Library is kept too (inLibrary false), which is how History lists it. Skipped in incognito
    /// like every other reading record.
    static func recordExternalRead(
        _ context: ModelContext, pkg: String, source: Int, series: ExternalSeries,
        chapter: String, chapterID: String?, position: Int, chapterCount: Int, page: Int, pageCount: Int
    ) {
        guard Privacy.recordsProgress else { return }
        let entry = externalEntry(context, pkg: pkg, source: source, series: series, chapterCount: chapterCount)
        if position > 0 { entry.lastChapter = position }
        entry.lastChapterTitle = chapter
        entry.lastPage = max(0, page)
        // How far into the chapter, so reaching its last page moves Continue on to the next one.
        entry.lastProgression = pageCount > 0 ? min(1, Double(page + 1) / Double(pageCount)) : 0
        if let chapterID {
            var log = entry.externalChapterLog
            if log.record(chapterID, page: page, pageCount: pageCount) { entry.externalChapterLog = log }
        }
        entry.lastReadAt = .now
        try? context.save()
    }

    /// Marks chapters read by hand (swipe or long-press on the series page). Continue still follows the chapter read
    /// last; when that chapter is one of these, it counts as finished and Continue moves on to the next one.
    static func markExternalRead(
        _ context: ModelContext, pkg: String, source: Int, series: ExternalSeries,
        chapters: [ExternalChapter], chapterCount: Int
    ) {
        guard !chapters.isEmpty else { return }
        let entry = externalEntry(context, pkg: pkg, source: source, series: series, chapterCount: chapterCount)
        var log = entry.externalChapterLog
        if log.markRead(chapters.map(\.url)) { entry.externalChapterLog = log }
        if entry.lastReadAt != nil, let title = entry.lastChapterTitle, chapters.contains(where: { $0.name == title }) {
            entry.lastProgression = 1
        }
        try? context.save()
    }

    /// Forgets which chapters were read and where: the Library's Mark as unread.
    func clearExternalChapterLog() {
        if !readChapterIDs.isEmpty { readChapterIDs = [] }
        if chapterPagesData != nil { chapterPagesData = nil }
    }

    /// A series that has been read stays behind for History, and one with chapters marked read keeps them; one with
    /// neither is deleted.
    func removeFromLibrary(_ context: ModelContext) {
        if lastReadAt == nil && readChapterIDs.isEmpty && chapterPagesData == nil { context.delete(self) } else { inLibrary = false }
        try? context.save()
    }
}

/// The add flow shared by the series pages and the Browse screens: when the Library has categories, adding (the series
/// page's button or a hold on a Browse cover) opens `LibraryCategoryDialog` to pick one; with none it adds at once. Both
/// show the toast. Attach `externalLibraryDialogs` once per screen.
@MainActor @Observable
final class ExternalLibraryController {
    /// A series waiting on the category dialog.
    struct Pending: Identifiable {
        let id: String
        /// The series' title, under the dialog's heading.
        let title: String
        /// Saves the series in the Library, in the category picked: its id, or nil for none.
        let save: @MainActor (ModelContext, String?) -> Void
    }

    var toast: String?
    var pending: Pending?

    func add(_ series: ExternalSeries, pkg: String, source: Int, chapterCount: Int = 0, context: ModelContext) {
        let key = SavedSeries.externalKey(pkg: pkg, source: source, url: series.url)
        add(Pending(id: key, title: series.title) { context, category in
            SavedSeries.addExternal(
                context, pkg: pkg, source: source, series: series, chapterCount: chapterCount, categoryID: category
            )
        }, context: context)
    }

    /// A plugin novel, the same way. `saved` runs once it is in the Library.
    func addNovel(
        _ novel: NovelPluginNovel, pluginID: String, chapterCount: Int = 0, context: ModelContext,
        saved: @escaping @MainActor () -> Void = {}
    ) {
        add(Pending(id: "novel|\(pluginID)|\(novel.path)", title: novel.name) { context, category in
            SavedSeries.addNovelPlugin(context, pluginID: pluginID, novel: novel, chapterCount: chapterCount, categoryID: category)
            saved()
        }, context: context)
    }

    /// Downloading a chapter of a series not in the Library saves it there at once, uncategorised: no dialog stands
    /// between the tap and the download. The toast still says it was added.
    func addForDownload(_ series: ExternalSeries, pkg: String, source: Int, chapterCount: Int = 0, context: ModelContext) {
        confirm(Pending(id: SavedSeries.externalKey(pkg: pkg, source: source, url: series.url), title: series.title) { context, _ in
            SavedSeries.addExternal(context, pkg: pkg, source: source, series: series, chapterCount: chapterCount)
        }, category: nil, context: context)
    }

    /// The same for a plugin novel. `saved` runs once it is in the Library.
    func addNovelForDownload(
        _ novel: NovelPluginNovel, pluginID: String, chapterCount: Int = 0, context: ModelContext,
        saved: @escaping @MainActor () -> Void = {}
    ) {
        confirm(Pending(id: "novel|\(pluginID)|\(novel.path)", title: novel.name) { context, _ in
            SavedSeries.addNovelPlugin(context, pluginID: pluginID, novel: novel, chapterCount: chapterCount)
            saved()
        }, category: nil, context: context)
    }

    /// Asks for a category when the Library has any, and adds straight away when it has none.
    func add(_ pending: Pending, context: ModelContext) {
        let categories = (try? context.fetch(FetchDescriptor<CategoryRecord>())) ?? []
        guard !categories.isEmpty else { return confirm(pending, category: nil, context: context) }
        // The dialog fades in over the page by itself; the full-screen cover it sits in must not slide up.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { self.pending = pending }
    }

    func confirm(_ pending: Pending, category: String?, context: ModelContext) {
        pending.save(context, category)
        toast = "Added to Library"
        AccessibilityNotification.Announcement("Added to Library").post()
    }

    /// Takes the dialog away once it has faded out, with no slide.
    func closeDialog() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { pending = nil }
    }

    func remove(_ saved: SavedSeries, context: ModelContext) {
        saved.removeFromLibrary(context)
        AccessibilityNotification.Announcement("Removed from Library").post()
    }

    /// A hold on a Browse cover: adds the series, through the category dialog when the Library has categories and at once
    /// when it has none, or takes a saved one out with nothing to confirm. The toast says which happened, and holding
    /// again undoes it.
    func toggle(_ series: ExternalSeries, pkg: String, source: Int, saved: SavedSeries?, context: ModelContext) {
        if let saved {
            remove(saved, context: context)
            toast = "Removed from Library"
        } else {
            add(series, pkg: pkg, source: source, context: context)
        }
    }

    /// The same hold on a novel plugin's cover.
    func toggleNovel(_ novel: NovelPluginNovel, pluginID: String, saved: SavedSeries?, context: ModelContext) {
        if let saved {
            remove(saved, context: context)
            toast = "Removed from Library"
        } else {
            addNovel(novel, pluginID: pluginID, context: context)
        }
    }
}

private struct ExternalLibraryDialogs: ViewModifier {
    @Bindable var controller: ExternalLibraryController
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var toastAnimation: Animation { reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0.15) }

    func body(content: Content) -> some View {
        content
            // A cover rather than an overlay, so the dim reaches over the navigation and tab bars and nothing behind
            // takes a tap while the dialog is up.
            .fullScreenCover(item: $controller.pending) { pending in
                LibraryCategoryDialog(
                    title: pending.title,
                    add: { category in controller.confirm(pending, category: category, context: context) },
                    close: { controller.closeDialog() }
                )
                .presentationBackground(.clear)
            }
            .overlay(alignment: .bottom) {
                if let message = controller.toast {
                    Text(message)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .chromeGlass(Capsule())
                        .padding(.bottom, 16)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        .accessibilityIdentifier("library-toast")
                }
            }
            .animation(toastAnimation, value: controller.toast)
            .task(id: controller.toast) {
                guard controller.toast != nil else { return }
                try? await Task.sleep(for: .seconds(2))
                controller.toast = nil
            }
    }
}

/// Where an added series goes when the Library has categories: a card in the middle of a dimmed screen with a row per
/// category, Cancel and Add. A series sits in one category, so picking a row clears the one picked before, and tapping the
/// picked row clears it; Add with nothing picked files the series under no category (the Library's All pill). The gear
/// opens the category manager, and the rows follow whatever is made, renamed or deleted there. A tap on the dim cancels.
private struct LibraryCategoryDialog: View {
    let title: String
    /// Saves the series in the category picked (nil for none).
    let add: (String?) -> Void
    /// Takes the dialog off screen once it has faded out.
    let close: () -> Void

    @Query(sort: \CategoryRecord.name) private var categories: [CategoryRecord]
    @State private var picked: String?
    @State private var shown = false
    @State private var closing = false
    @State private var managing = false
    /// The rows' own height, so the list is as tall as its categories and no taller.
    @State private var rowsHeight: CGFloat = 0
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let radius: CGFloat = 28
    /// The most the list grows before it scrolls.
    private static let maxRowsHeight: CGFloat = 400
    private static let inset: CGFloat = 22
    /// Seconds the dialog takes to fade out.
    private static let fadeOut = 0.15

    /// The picked category while it still exists: one deleted from the manager counts as nothing picked.
    private var choice: String? {
        guard let picked, categories.contains(where: { $0.id.uuidString == picked }) else { return nil }
        return picked
    }

    var body: some View {
        ZStack {
            Color.black.opacity(shown ? 0.4 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { finish(adding: false) }
                .accessibilityHidden(true)
            card
                .frame(maxWidth: 420)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .scaleEffect(shown || reduceMotion ? 1 : 0.94)
                .opacity(shown ? 1 : 0)
        }
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.3, bounce: 0)) { shown = true }
        }
        .sheet(isPresented: $managing) { CategoryManagerView() }
        .sensoryFeedback(.selection, trigger: picked) { _, _ in hapticsEnabled }
        .task(id: closing) {
            guard closing else { return }
            try? await Task.sleep(for: .seconds(Self.fadeOut + 0.02))
            close()
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            // As tall as the rows, up to `maxRowsHeight`, then it scrolls. A scroll view takes all the height it is offered,
            // so it is held to the rows' measured height; on a short screen it gives way to the header and buttons.
            ScrollView {
                rows.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowsHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: min(rowsHeight, Self.maxRowsHeight))
            buttons
        }
        .background(Theme.groupedRow, in: RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 24, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { finish(adding: false) }
        .accessibilityIdentifier("library-category-dialog")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add to Library")
                    .font(Theme.sectionHeader)
                    .foregroundStyle(Theme.label)
                    .accessibilityAddTraits(.isHeader)
                Text(title)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(2)
            }
            .padding(.top, 2)
            Spacer(minLength: 0)
            Button { managing = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, -8)
            .padding(.trailing, -12)
            .accessibilityLabel("Manage categories")
        }
        .padding(.top, Self.inset)
        .padding(.horizontal, Self.inset)
        // The first row's own padding adds the rest of the gap under the title.
        .padding(.bottom, 4)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            if categories.isEmpty {
                Text("No categories")
                    .font(Theme.row)
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .padding(.horizontal, Self.inset)
            }
            ForEach(categories) { category in
                row(category)
            }
        }
    }

    private func row(_ category: CategoryRecord) -> some View {
        let id = category.id.uuidString
        let selected = choice == id
        return Button {
            picked = selected ? nil : id
        } label: {
            HStack(spacing: 14) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(selected ? Theme.accent : Theme.secondary)
                    .accessibilityHidden(true)
                Text(category.name)
                    .font(Theme.row)
                    .foregroundStyle(Theme.label)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Self.inset)
            .padding(.vertical, 4)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(DialogRowStyle())
        .accessibilityLabel(category.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Cancel on the left and Add on the right, or Add over Cancel when the text is too large for one line.
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                cancelButton
                Spacer(minLength: 0)
                addButton(stacked: false)
            }
            VStack(spacing: 8) {
                addButton(stacked: true)
                cancelButton
            }
        }
        .padding(.horizontal, Self.inset - 6)
        .padding(.top, 8)
        .padding(.bottom, Self.inset - 6)
    }

    private var cancelButton: some View {
        Button { finish(adding: false) } label: {
            Text("Cancel")
                .font(Theme.row.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("library-category-cancel")
    }

    /// The one accent-filled control in the dialog. Stacked, it spans the card and wraps rather than clip.
    private func addButton(stacked: Bool) -> some View {
        Button { finish(adding: true) } label: {
            // "Add" whether or not a row is picked: with none, the series goes under All, which is the series in no category.
            Text("Add")
                .font(Theme.row.weight(.semibold))
                .foregroundStyle(Theme.onAccent)
                .lineLimit(stacked ? nil : 1)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
                .frame(maxWidth: stacked ? .infinity : nil, minHeight: 44)
                .background(Theme.accent, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("library-category-add")
    }

    /// Saves (when adding) straight away, so the page behind already shows the series as saved, then fades the dialog
    /// out; the task on `closing` takes it off screen once the fade is done. A second tap while it fades does nothing.
    private func finish(adding: Bool) {
        guard !closing else { return }
        closing = true
        if adding { add(choice) }
        withAnimation(.easeOut(duration: Self.fadeOut)) { shown = false }
    }
}

/// A dialog row: the row lights up a little while pressed, as a list row does.
private struct DialogRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Theme.label.opacity(configuration.isPressed ? 0.08 : 0))
    }
}

/// The button style for a Browse cover: it shrinks to 0.97 while held and eases back. Reduce Motion skips the scale.
/// A style, not a gesture: a gesture on the cover would claim the touch from the scroll view.
struct CoverPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let animation: Animation = .easeOut(duration: configuration.isPressed ? 0.15 : 0.2)
        return configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(animation, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == CoverPressStyle {
    static var coverPress: CoverPressStyle { CoverPressStyle() }
}

/// Browse covers and search rows, and the series page's titles and genres (`holdAction`): a tap opens the series, and
/// holding the button still for `HoldPress.duration` runs `onHold`. It reads the button's own pressed state instead of
/// adding a gesture, so a drag that starts on a cover still scrolls the grid, and the release that ends a hold does not
/// also open the series.
/// `look` draws the button as it would on its own.
struct LibraryHoldStyle<Look: ButtonStyle>: PrimitiveButtonStyle {
    let look: Look
    let onHold: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        LibraryHoldButton(configuration: configuration, look: look, onHold: onHold)
    }
}

private struct LibraryHoldButton<Look: ButtonStyle>: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let look: Look
    let onHold: () -> Void
    @State private var press = HoldPress()
    @State private var holds = 0
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true

    var body: some View {
        Button(role: configuration.role) {
            if !press.endHold() { configuration.trigger() }
        } label: {
            configuration.label
        }
        .buttonStyle(HoldTrackingStyle(look: look, press: press) {
            holds += 1
            onHold()
        })
        .sensoryFeedback(.impact(weight: .medium), trigger: holds) { _, _ in hapticsEnabled }
    }
}

/// Draws `look` and hands each change of the pressed state to `press`, which times the hold.
private struct HoldTrackingStyle<Look: ButtonStyle>: ButtonStyle {
    let look: Look
    let press: HoldPress
    let onHold: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        look.makeBody(configuration: configuration)
            .onChange(of: configuration.isPressed) { _, pressed in
                press.pressChanged(pressed, onHold: onHold)
            }
    }
}

/// One button's press. A class, so timing it never redraws the button mid-press.
@MainActor
private final class HoldPress {
    /// How long the button stays pressed before the hold acts. Shorter than the system long-press, so adding feels
    /// immediate; still well past a tap, which lifts within about 150 ms.
    static let duration = Duration.milliseconds(250)
    /// The hold already acted during this press, so its release must not also open the series.
    private var held = false
    private var onHold: (() -> Void)?
    private var timer: Task<Void, Never>?

    func pressChanged(_ pressed: Bool, onHold: @escaping () -> Void) {
        timer?.cancel()
        if pressed {
            held = false
            self.onHold = onHold
            timer = Task { [weak self] in
                do { try await Task.sleep(for: Self.duration) } catch { return }
                self?.fire()
            }
        } else if held {
            // A release clears it in endHold. A hold that then scrolled or slid off the cover never releases on it,
            // so clear it here once any release has had its turn, or the next tap would be swallowed.
            timer = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                self?.held = false
            }
        }
    }

    /// The button's action: true when this release ends a hold that already acted.
    func endHold() -> Bool {
        defer { held = false }
        return held
    }

    private func fire() {
        held = true
        onHold?()
    }
}

private struct ExternalLibraryActions<Look: ButtonStyle>: ViewModifier {
    let controller: ExternalLibraryController
    let pkg: String
    let source: Int
    let series: ExternalSeries
    /// The Library entry; nil when the series is not in the Library.
    let saved: SavedSeries?
    let look: Look
    @Environment(\.modelContext) private var context

    func body(content: Content) -> some View {
        content.libraryHold(saved: saved != nil, style: look) {
            controller.toggle(series, pkg: pkg, source: source, saved: saved, context: context)
        }
    }
}

extension View {
    func externalLibraryDialogs(_ controller: ExternalLibraryController) -> some View {
        modifier(ExternalLibraryDialogs(controller: controller))
    }

    /// A hold on the button runs `toggle` (add to the Library, or take out when `saved`); VoiceOver gets the same as a
    /// named action. Sets the button style, so pass the look the button would otherwise have as `style`.
    func libraryHold<Look: ButtonStyle>(saved: Bool, style: Look, toggle: @escaping () -> Void) -> some View {
        buttonStyle(LibraryHoldStyle(look: style, onHold: toggle))
            .accessibilityValue(saved ? "In Library" : "")
            .accessibilityAction(named: saved ? "Remove from Library" : "Add to Library", toggle)
    }

    /// A hold on the button runs `action`, and the release that ends the hold does not also tap it; VoiceOver gets the same
    /// as an action called `name`. Sets the button style, so pass the look the button would otherwise have as `style`.
    func holdAction<Look: ButtonStyle>(_ name: String, style: Look, perform action: @escaping () -> Void) -> some View {
        buttonStyle(LibraryHoldStyle(look: style, onHold: action))
            .accessibilityAction(named: name, action)
    }

    /// Holding the cover adds the series to the Library (through the category dialog when the Library has categories, at
    /// once when it has none), or takes a saved one out with nothing to confirm. Sets the button style, so pass the look
    /// the button would otherwise have as `style`.
    func externalLibraryActions<Look: ButtonStyle>(
        _ controller: ExternalLibraryController, pkg: String, source: Int, series: ExternalSeries, saved: SavedSeries?,
        style: Look
    ) -> some View {
        modifier(ExternalLibraryActions(controller: controller, pkg: pkg, source: source, series: series, saved: saved, look: style))
    }

    /// A saved cover is dimmed a little and carries a bookmark in its corner, the series page's Library mark; both ease in
    /// when the series is added, no bounce.
    func libraryBadge(_ saved: Bool) -> some View { modifier(LibraryBadge(saved: saved)) }
}

private struct LibraryBadge: ViewModifier {
    let saved: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var popAnimation: Animation { .easeOut(duration: 0.2) }

    func body(content: Content) -> some View {
        content
            .opacity(saved ? 0.6 : 1)
            .animation(.easeOut(duration: 0.2), value: saved)
            .overlay(alignment: .topLeading) {
                if saved {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(5)
                        .background(.black.opacity(0.7), in: Circle()) // dark like CoverBadge: an accent circle vanishes on indigo covers
                        .padding(4)
                        .accessibilityHidden(true)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .animation(popAnimation, value: saved)
    }
}

extension [SavedSeries] {
    /// External entries by `SavedSeries.externalKey`, so a grid finds each cover's entry in one lookup.
    var externalByKey: [String: SavedSeries] {
        Dictionary(compactMap { entry in entry.externalKey.map { ($0, entry) } }, uniquingKeysWith: { first, _ in first })
    }
}
