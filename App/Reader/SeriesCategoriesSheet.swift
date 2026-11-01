import ReaderCore
import SwiftData
import SwiftUI

/// The series the ⋯ menu's Edit Categories edits: its Library record, when it has one, and the name its downloaded chapters carry.
struct SeriesCategoriesTarget: Identifiable {
    var seriesName: String
    var saved: SavedSeries?

    var id: String { seriesName }
}

/// Puts one series in a category, the same way the Library's long-press does, and opens the category manager.
struct SeriesCategoriesSheet: View {
    let target: SeriesCategoriesTarget
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CategoryRecord.name) private var categories: [CategoryRecord]
    @Query private var comics: [ComicRecord]
    @State private var managing = false

    /// Downloaded chapters of this series; a single file with no series name is its own series.
    private var mine: [ComicRecord] {
        comics.filter { $0.seriesName == target.seriesName || ($0.seriesName == nil && $0.title == target.seriesName) }
    }

    private var saved: SavedSeries? { target.saved?.inLibrary == true ? target.saved : nil }
    private var inLibrary: Bool { saved != nil || !mine.isEmpty }

    private var currentID: String? { saved?.categoryID ?? mine.first?.category?.id.uuidString }

    var body: some View {
        NavigationStack {
            ThemedList {
                Section {
                    row("None", selected: currentID == nil) { assign(nil) }
                    ForEach(categories) { category in
                        row(category.name, selected: currentID == category.id.uuidString) { assign(category) }
                    }
                } footer: {
                    if !inLibrary {
                        Text("Add the series to your Library to put it in a category.")
                    }
                }
                Section {
                    Button("Manage categories", systemImage: "folder") { managing = true }
                }
            }
            .navigationTitle("Categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $managing) { CategoryManagerView() }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(Theme.label)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
        }
        .disabled(!inLibrary)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func assign(_ category: CategoryRecord?) {
        for comic in mine { comic.category = category }
        saved?.categoryID = category?.id.uuidString
        try? modelContext.save()
    }
}
