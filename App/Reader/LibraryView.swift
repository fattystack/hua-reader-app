import ReaderCore
import SwiftData
import SwiftUI

struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(ImportController.self) private var importer
    @Query(sort: \ComicRecord.addedAt, order: .reverse) private var comics: [ComicRecord]
    @Query(sort: \CategoryRecord.name) private var categories: [CategoryRecord]
    @Query(filter: #Predicate<SavedSeries> { $0.inLibrary }, sort: \SavedSeries.addedAt, order: .reverse) private var savedSeries: [SavedSeries]

    @AppStorage("librarySort") private var sortRaw = LibrarySort.dateAdded.rawValue
    @AppStorage("categoryFilter") private var filterRaw = CategoryFilter.all.storageKey
    @AppStorage("libraryGrid") private var isGrid = true
    @AppStorage("libraryUnreadOnly") private var unreadOnly = false
    @AppStorage("librarySource") private var sourceRaw = ""
    @State private var query = ""
    @State private var pendingDelete: ComicRecord?
    @State private var showCategories = false
    @State private var status: ReadingStatus?

    private var sort: LibrarySort { LibrarySort(rawValue: sortRaw) ?? .dateAdded }
    private var filter: CategoryFilter { CategoryFilter.from(storageKey: filterRaw) }

    /// Derived from reading progress: there is no stored "Plan to Read" status.
    private enum ReadingStatus: String, CaseIterable, Identifiable {
        case reading = "Reading"
        case planToRead = "Plan to Read"
        case completed = "Completed"

        var id: String { rawValue }

        init(_ comic: ComicRecord) {
            if comic.lastReadAt == nil { self = .planToRead }
            else if comic.libraryItem().pagesLeft == 0 { self = .completed }
            else { self = .reading }
        }
    }

    private var visible: [ComicRecord] {
        let byID = Dictionary(uniqueKeysWithValues: comics.map { ($0.id.uuidString, $0) })
        let activeFilter = resolvedFilter
        return LibraryOrganizer.arrange(
            comics.map { $0.libraryItem() },
            filter: activeFilter,
            sort: sort,
            query: query,
            unreadOnly: unreadOnly,
            source: sourceRaw.isEmpty ? nil : sourceRaw
        ).compactMap { byID[$0.id] }.filter { status == nil || ReadingStatus($0) == status }
    }

    /// Saved series have a category only when they were added with one, and no status or source, so those filters hide them; the search box still applies.
    private var visibleSaved: [SavedSeries] {
        guard status == nil, !unreadOnly, sourceRaw.isEmpty else { return [] }
        let known = Set(categories.map { $0.id.uuidString })
        let shown = savedSeries.filter { resolvedFilter.includes(categoryID: $0.categoryID.flatMap { known.contains($0) ? $0 : nil }) }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? shown : shown.filter { TitlePreferences.matches(term, title: $0.title, alternativeTitles: $0.alternativeTitles) }
    }

    private var resolvedFilter: CategoryFilter {
        if case .category(let id) = filter, !categories.contains(where: { $0.id.uuidString == id }) {
            return .all
        }
        return filter
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 104, maximum: 200), spacing: 10)]
    }

    private var sources: [String] { Set(comics.map(\.sourceRaw)).sorted() }

    private func unreadCount(_ filter: (ComicRecord) -> Bool) -> Int {
        comics.filter { filter($0) && $0.libraryItem().isUnread }.count
    }

    var body: some View {
        let visible = visible
        return NavigationStack {
            Group {
                if comics.isEmpty && savedSeries.isEmpty {
                    emptyLibrary
                } else {
                    content(visible)
                }
            }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $query, prompt: "Search your library")
            .toolbar { toolbar }
            .navigationDestination(for: UUID.self) { id in
                if let comic = comics.first(where: { $0.id == id }) { ComicDetailView(comic: comic) }
            }
            .navigationDestination(for: OPDSLocation.self) { OPDSFeedView(location: $0) }
            .komgaDestinations()
            .navigationDestination(for: ExternalSeriesRoute.self) { ExternalSeriesView(route: $0) }
            .confirmationDialog(
                "Delete from library?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { comic in
                Button("Delete “\(comic.title)”", role: .destructive) { delete(comic) }
            } message: { comic in
                Text("“\(comic.title)” will be removed from this device.")
            }
            .sheet(isPresented: $showCategories) {
                CategoryManagerView()
            }
            .dropDestination(for: URL.self) { urls, _ in
                let tokens = urls.filter(\.isFileURL).map(SecurityScope.init)
                guard !tokens.isEmpty else { return false }
                Task { await importer.importFiles(tokens, context: modelContext) }
                return true
            }
        }
    }

    private var statusChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ReadingStatus.allCases) { item in
                    let count = comics.filter { ReadingStatus($0) == item }.count
                    let selected = status == item
                    Button { status = selected ? nil : item } label: {
                        HStack(spacing: 6) {
                            Text(item.rawValue).fontWeight(.semibold)
                            Text("\(count)").foregroundStyle(selected ? .white.opacity(0.75) : .secondary)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(selected ? Color.accentColor : Color(.secondarySystemFill), in: Capsule())
                        .foregroundStyle(selected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(item.rawValue), \(count)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func content(_ visible: [ComicRecord]) -> some View {
        ScrollView {
            statusChips.padding(.bottom, 12)
            let saved = visibleSaved
            if !saved.isEmpty {
                Text("Saved Series").font(.title3.bold()).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
                LazyVStack(spacing: 0) {
                    ForEach(saved) { series in
                        SavedSeriesRow(series: series, subtitle: series.progressText ?? "Saved")
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Remove from Library", systemImage: "heart.slash", role: .destructive) {
                                    series.inLibrary = false
                                    try? modelContext.save()
                                }
                            }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                if !visible.isEmpty {
                    Text("Downloaded").font(.title3.bold()).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
                }
            }
            if visible.isEmpty && !(comics.isEmpty && !saved.isEmpty) {
                Group {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ContentUnavailableView(
                            "No matching comics",
                            systemImage: "folder",
                            description: Text("Change the category or filters, or import a comic.")
                        )
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
                .containerRelativeFrame(.vertical) { height, _ in height * 0.6 }
            } else if isGrid {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(visible) { comic in comicButton(comic) { ComicCard(comic: comic) } }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(visible) { comic in comicButton(comic) { ComicRow(comic: comic) } }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
    }

    private func comicButton<Label: View>(
        _ comic: ComicRecord, @ViewBuilder label: () -> Label
    ) -> some View {
        NavigationLink(value: comic.id) { label() }
            .buttonStyle(.plain)
            .contextMenu { comicMenu(comic) }
    }

    private var emptyLibrary: some View {
        ContentUnavailableView {
            Label("Your library is empty", systemImage: "books.vertical")
        } description: {
            Text("Reader doesn’t come with any comics. Import CBZ, ZIP, or images you already have from Files or iCloud Drive. Everything stays on this device.")
        } actions: {
            Button("Import") { importer.requestPicker() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityLabel("Import comics")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Category", selection: $filterRaw) {
                    Text("All (\(unreadCount { _ in true }))").tag(CategoryFilter.all.storageKey)
                    Text("Uncategorized (\(unreadCount { $0.category == nil }))").tag(CategoryFilter.uncategorized.storageKey)
                    ForEach(categories) { category in
                        Text("\(category.name) (\(unreadCount { $0.category?.id == category.id }))").tag(CategoryFilter.category(category.id.uuidString).storageKey)
                    }
                }
                Toggle("Unread only", systemImage: "circle.fill", isOn: $unreadOnly)
                Picker("Source", selection: $sourceRaw) {
                    Text("All sources").tag("")
                    ForEach(sources, id: \.self) { Text(sourceTitle($0)).tag($0) }
                }
            } label: {
                Image(systemName: unreadOnly || !sourceRaw.isEmpty || filter != .all
                    ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .accessibilityLabel("Filter")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("View as", selection: $isGrid) {
                    Label("Grid", systemImage: "square.grid.2x2").tag(true)
                    Label("List", systemImage: "list.bullet").tag(false)
                }
                Picker("Sort by", selection: $sortRaw) {
                    ForEach(LibrarySort.allCases) { item in
                        Text(item.label).tag(item.rawValue)
                    }
                }
                Button("Edit Categories", systemImage: "folder") { showCategories = true }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("Sort and categories")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                importer.requestPicker()
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("Import comics")
        }
    }

    @ViewBuilder
    private func comicMenu(_ comic: ComicRecord) -> some View {
        Button("Mark as Unread", systemImage: "circle") { markUnread(comic) }
        Menu("Category", systemImage: "folder") {
            Button("None") { assign(comic, category: nil) }
            ForEach(categories) { category in
                Button(category.name) { assign(comic, category: category) }
            }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = comic }
    }

    private func markUnread(_ comic: ComicRecord) {
        comic.lastPage = 0
        comic.lastReadAt = nil
        try? modelContext.save()
    }

    private func assign(_ comic: ComicRecord, category: CategoryRecord?) {
        comic.category = category
        try? modelContext.save()
    }

    private func delete(_ comic: ComicRecord) {
        LibraryFiles.remove(id: comic.id)
        modelContext.delete(comic)
        try? modelContext.save()
        pendingDelete = nil
    }
}

private struct ComicCard: View {
    let comic: ComicRecord

    var body: some View {
        let left = comic.libraryItem().pagesLeft
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                FileImage(url: LibraryFiles.pageURL(id: comic.id, file: comic.coverFileName), maxPixel: 720)
            }
            .overlay(alignment: .bottom) { CoverTitleOverlay(title: comic.title) }
            .overlay(alignment: .topLeading) {
                CoverBadge(highlight: left > 0 && comic.lastReadAt != nil ? left : nil, total: comic.pageCount)
                    .padding(6)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(comic.title), \(comic.progress.label), \(comic.pageCount) pages")
            .accessibilityHint("Opens details")
    }
}

/// Pages left on a started comic, a dot on a new one, nothing once finished.
private struct UnreadBadge: View {
    let comic: ComicRecord

    var body: some View {
        let left = comic.libraryItem().pagesLeft
        if left > 0 && comic.lastReadAt == nil {
            Circle().fill(Color.accentColor).frame(width: 10, height: 10).accessibilityHidden(true)
        } else if left > 0 {
            Text("\(left)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor, in: Capsule())
                .accessibilityHidden(true)
        }
    }
}

/// "CBZ", "ZIP", "Images".
private func sourceTitle(_ raw: String) -> String {
    raw == "images" ? "Images" : raw.uppercased()
}

private struct ComicRow: View {
    let comic: ComicRecord

    var body: some View {
        HStack(spacing: 12) {
            Color.clear
                .frame(width: 48, height: 72)
                .overlay { FileImage(url: LibraryFiles.pageURL(id: comic.id, file: comic.coverFileName), maxPixel: 240) }
                .overlay(alignment: .topTrailing) { UnreadBadge(comic: comic).padding(3) }
                .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(comic.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text("\(comic.progress.label) · \(comic.pageCount) \(comic.pageCount == 1 ? "page" : "pages") · \(sourceTitle(comic.sourceRaw))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(comic.title), \(comic.progress.label), \(comic.pageCount) pages")
        .accessibilityHint("Opens details")
    }
}

struct ReaderCover: ViewModifier {
    @Binding var comicID: UUID?
    @Query private var comics: [ComicRecord]

    func body(content: Content) -> some View {
        content.fullScreenCover(
            isPresented: Binding(
                get: { comicID != nil },
                set: { if !$0 { comicID = nil } }
            )
        ) {
            if let comicID, let comic = comics.first(where: { $0.id == comicID }) {
                ReaderView(comic: comic)
            } else {
                ContentUnavailableView("Comic not found", systemImage: "book.closed")
            }
        }
    }
}
