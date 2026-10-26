import ReaderCore
import SwiftData
import SwiftUI

struct CategoryManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CategoryRecord.name) private var categories: [CategoryRecord]
    @State private var draft: CategoryDraft?
    @State private var pendingDelete: CategoryRecord?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if categories.isEmpty {
                    ContentUnavailableView {
                        Label("No categories", systemImage: "folder")
                    } description: {
                        Text("Group comics you import, then filter the library by category.")
                    } actions: {
                        Button("New Category") { draft = .create }
                    }
                } else {
                    List {
                        ForEach(categories) { category in
                            Button(category.name) { draft = .rename(category.id) }
                                .swipeActions {
                                    Button("Delete", role: .destructive) { pendingDelete = category }
                                }
                        }
                    }
                }
            }
            .navigationTitle("Categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("New Category", systemImage: "plus") { draft = .create }
                        .accessibilityLabel("New category")
                }
            }
            .sheet(item: $draft) { draft in
                CategoryNameSheet(
                    title: draft.title,
                    initialName: initialName(for: draft),
                    onSave: { name in save(name, draft: draft) }
                )
            }
            .confirmationDialog(
                "Delete category?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { category in
                Button("Delete “\(category.name)”", role: .destructive) {
                    modelContext.delete(category)
                    try? modelContext.save()
                    pendingDelete = nil
                }
            } message: { _ in
                Text("Comics in this category stay in your library.")
            }
            .alert(
                "Category",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func initialName(for draft: CategoryDraft) -> String {
        guard case .rename(let id) = draft else { return "" }
        return categories.first { $0.id == id }?.name ?? ""
    }

    private func save(_ raw: String, draft: CategoryDraft) -> Bool {
        guard let name = CategoryName.normalized(raw) else { return false }
        let editingID: UUID? = if case .rename(let id) = draft { id } else { nil }
        let duplicate = categories.contains { category in
            category.id != editingID && category.name.caseInsensitiveCompare(name) == .orderedSame
        }
        if duplicate {
            errorMessage = "A category named “\(name)” already exists."
            return false
        }
        if let editingID, let category = categories.first(where: { $0.id == editingID }) {
            category.name = name
        } else {
            modelContext.insert(CategoryRecord(name: name))
        }
        try? modelContext.save()
        return true
    }
}

private enum CategoryDraft: Identifiable {
    case create
    case rename(UUID)

    var id: String {
        switch self {
        case .create: "create"
        case .rename(let id): id.uuidString
        }
    }

    var title: String {
        switch self {
        case .create: "New Category"
        case .rename: "Rename Category"
        }
    }
}

private struct CategoryNameSheet: View {
    let title: String
    @State var name: String
    var onSave: (String) -> Bool
    @Environment(\.dismiss) private var dismiss

    init(title: String, initialName: String, onSave: @escaping (String) -> Bool) {
        self.title = title
        _name = State(initialValue: initialName)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                    .textInputAutocapitalization(.words)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if onSave(name) { dismiss() }
                    }
                    .disabled(CategoryName.normalized(name) == nil)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
