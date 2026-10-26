import ReaderCore
import SwiftData
import SwiftUI

struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(ImportController.self) private var importer
    @Query(sort: \ComicRecord.addedAt, order: .reverse) private var comics: [ComicRecord]
    @Query(sort: \CategoryRecord.name) private var categories: [CategoryRecord]

    @AppStorage("librarySort") private var sortRaw = LibrarySort.dateAdded.rawValue
    @AppStorage("categoryFilter") private var filterRaw = CategoryFilter.all.storageKey
    @State private var query = ""
    @State private var openID: UUID?
    @State private var pendingDelete: ComicRecord?
    @State private var showCategories = false

    private var sort: LibrarySort { LibrarySort(rawValue: sortRaw) ?? .dateAdded }
    private var filter: CategoryFilter { CategoryFilter.from(storageKey: filterRaw) }

    private var visible: [ComicRecord] {
        let byID = Dictionary(uniqueKeysWithValues: comics.map { ($0.id.uuidString, $0) })
        let activeFilter = resolvedFilter
        return LibraryOrganizer.arrange(
            comics.map { $0.libraryItem() },
            filter: activeFilter,
            sort: sort,
            query: query
        ).compactMap { byID[$0.id] }
    }

    private var resolvedFilter: CategoryFilter {
        if case .category(let id) = filter, !categories.contains(where: { $0.id.uuidString == id }) {
            return .all
        }
        return filter
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 148, maximum: 220), spacing: 16)]
    }

    var body: some View {
        NavigationStack {
            Group {
                if comics.isEmpty {
                    emptyLibrary
                } else if visible.isEmpty {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ContentUnavailableView(
                            "No comics in this category",
                            systemImage: "folder",
                            description: Text("Choose another category, or import a comic.")
                        )
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 20) {
                            ForEach(visible) { comic in
                                Button {
                                    openID = comic.id
                                } label: {
                                    ComicCard(comic: comic)
                                }
                                .buttonStyle(.plain)
                                .contextMenu { comicMenu(comic) }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                    }
                }
            }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $query, prompt: "Search your library")
            .toolbar { toolbar }
            .modifier(ReaderCover(comicID: $openID))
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
        ToolbarItem(placement: .topBarLeading) {
            Picker("Category", selection: $filterRaw) {
                Text("All").tag(CategoryFilter.all.storageKey)
                Text("Uncategorized").tag(CategoryFilter.uncategorized.storageKey)
                ForEach(categories) { category in
                    Text(category.name).tag(CategoryFilter.category(category.id.uuidString).storageKey)
                }
            }
            .accessibilityLabel("Filter by category")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Sort by", selection: $sortRaw) {
                    ForEach(LibrarySort.allCases) { item in
                        Text(item.label).tag(item.rawValue)
                    }
                }
                Button("Edit Categories", systemImage: "folder") { showCategories = true }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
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
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay {
                    FileImage(url: LibraryFiles.pageURL(id: comic.id, file: comic.coverFileName), maxPixel: 720)
                }
                .overlay(alignment: .bottom) {
                    if let fraction = comic.progress.fraction {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(.black.opacity(0.45))
                                Rectangle()
                                    .fill(Color.accentColor)
                                    .frame(width: geo.size.width * fraction)
                            }
                        }
                        .frame(height: 4)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(comic.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text("\(comic.progress.label) · \(comic.pageCount) \(comic.pageCount == 1 ? "page" : "pages")")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(comic.title), \(comic.progress.label), \(comic.pageCount) pages")
        .accessibilityHint("Opens the reader")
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
