import ReaderCore
import SwiftUI

/// A browse list chip, as mihon's row under the source's search bar: Popular, Latest, Filter and saved searches.
/// The chosen one is tinted with the accent and shows a check; the rest are outlined with their icon.
struct BrowseChip: View {
    let title: String
    var icon: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: Theme.pillHeight)
            .background(selected ? Theme.accent.opacity(0.18) : Color.clear, in: Capsule())
            .overlay { Capsule().strokeBorder(selected ? Color.clear : Theme.separator, lineWidth: 1) }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Saved searches per source, as Komikku keeps them: a name, the query and the filter states. Stored as JSON in
/// UserDefaults under the package and the source's index in it.
enum SavedSourceSearches {
    private static func key(pkg: String, source: Int) -> String { "savedSourceSearches.\(pkg).\(source)" }

    static func load(pkg: String, source: Int) -> [SavedSourceSearch] {
        guard let data = UserDefaults.standard.data(forKey: key(pkg: pkg, source: source)) else { return [] }
        return (try? JSONDecoder().decode([SavedSourceSearch].self, from: data)) ?? []
    }

    static func save(_ list: [SavedSourceSearch], pkg: String, source: Int) {
        let key = key(pkg: pkg, source: source)
        guard !list.isEmpty, let data = try? JSONEncoder().encode(list) else {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        UserDefaults.standard.set(data, forKey: key)
    }
}

/// The source's own filters, as mihon's filter sheet (Komikku's, with Save and saved searches): Reset reads the
/// source's list again, Filter searches with the states set here. Edits stay in the sheet until Filter is tapped.
struct SourceFilterSheet: View {
    @Binding var filters: [SourceFilter]
    /// Changes when the list is replaced (Reset, another source), so rows drop their expanded state.
    let version: Int
    let savedSearches: [SavedSourceSearch]
    let onReset: () -> Void
    let onFilter: () -> Void
    let onSave: (String) -> Void
    let onOpen: (SavedSourceSearch) -> Void
    let onDelete: (SavedSourceSearch) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.separator).frame(height: Theme.hairline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !savedSearches.isEmpty { saved }
                    ForEach(filters.indices, id: \.self) { index in
                        SourceFilterRow(filter: binding(index))
                    }
                }
                .id(version)
                .padding(.vertical, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Theme.background)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.background)
        .alert("Save search", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") {
                onSave(name)
                name = ""
            }
            Button("Cancel", role: .cancel) { name = "" }
        } message: {
            Text("The search and these filters show as a chip beside Popular and Latest.")
        }
    }

    /// Reset on the left in the accent; Save and the one filled Filter button on the right.
    private var header: some View {
        HStack(spacing: 4) {
            Button("Reset", action: onReset)
                .font(.body)
                .foregroundStyle(Theme.accent)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityHint("Puts every filter back to the source's default")
            Spacer(minLength: 0)
            Button("Save") { naming = true }
                .font(.body)
                .foregroundStyle(Theme.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .padding(.horizontal, 8)
                .accessibilityHint("Keeps this search and its filters under a name")
            Button {
                onFilter()
                dismiss()
            } label: {
                Text("Filter")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 40)
                    .background(Theme.accent, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("source-filter-apply")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 8)
    }

    /// Komikku's saved search row: tap one to run it, press and hold to delete it.
    private var saved: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Saved searches")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.secondary)
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(savedSearches) { search in
                        BrowseChip(title: search.name, selected: false) {
                            dismiss()
                            onOpen(search)
                        }
                        .contextMenu {
                            Button("Delete", systemImage: "trash", role: .destructive) { onDelete(search) }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    /// A row binding that survives the list being replaced while a row still draws.
    private func binding(_ index: Int) -> Binding<SourceFilter> {
        Binding(
            get: { filters.indices.contains(index) ? filters[index] : SourceFilter(kind: .other, name: "") },
            set: { if filters.indices.contains(index) { filters[index] = $0 } }
        )
    }
}

/// One filter in the sheet, by kind as mihon draws them: a heading, a divider, a check box, a three-way box, a text
/// field, a drop-down for a Select, and Sort and Group rows that open to show their options.
struct SourceFilterRow: View {
    @Binding var filter: SourceFilter
    @State private var expanded = false

    var body: some View {
        switch filter.kind {
        case .header:
            if !filter.name.isEmpty {
                Text(filter.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 6)
                    .accessibilityAddTraits(.isHeader)
            }
        case .separator:
            Rectangle().fill(Theme.separator).frame(height: Theme.hairline).padding(.vertical, 8)
        case .checkbox:
            boxRow(state: filter.checked ? .include : .any) { filter.checked.toggle() }
                .accessibilityValue(filter.checked ? "On" : "Off")
        case .tristate:
            boxRow(state: filter.triState) { filter.triState = filter.triState.cycled }
                .accessibilityValue(filter.triState == .include ? "Included" : filter.triState == .exclude ? "Excluded" : "Off")
                .accessibilityHint("Tap to include, again to exclude, again to clear")
        case .text:
            textField
        case .select:
            select
        case .sort:
            collapsible(detail: sortDetail) { sortOptions }
        case .group:
            if filter.isShown {
                collapsible(detail: groupDetail) { children }
            }
        case .other:
            EmptyView()
        }
    }

    private func boxRow(state: TriFilter, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                FilterBox(state: state)
                Text(filter.name).font(.body).foregroundStyle(Theme.label)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(filter.name)
    }

    /// An outlined field with the name as its placeholder, lifted onto the border once there is text.
    private var textField: some View {
        HStack(spacing: 8) {
            TextField(filter.name, text: $filter.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
            if !filter.text.isEmpty {
                Button { filter.text = "" } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear \(filter.name)")
            }
        }
        .padding(.leading, 14)
        .frame(minHeight: 52)
        .overlay {
            RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: 1)
        }
        .overlay(alignment: .topLeading) {
            if !filter.text.isEmpty {
                Text(filter.name)
                    .font(.caption2)
                    .foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 4)
                    .background(Theme.background)
                    .offset(x: 10, y: -7)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    /// The name, the chosen value and a chevron; the options open in a menu.
    private var select: some View {
        Menu {
            Picker(filter.name, selection: $filter.state) {
                ForEach(filter.values.indices, id: \.self) { index in
                    Text(Self.label(filter.values[index])).tag(index)
                }
            }
        } label: {
            HStack(spacing: 10) {
                Text(filter.name).font(.body).foregroundStyle(Theme.label)
                Spacer(minLength: 12)
                Text(Self.label(filter.selectedValue ?? ""))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(filter.name)
        .accessibilityValue(Self.label(filter.selectedValue ?? ""))
    }

    /// Some sources start a Select with an empty option for "no choice".
    private static func label(_ value: String) -> String { value.isEmpty ? "None" : value }

    private func collapsible<Content: View>(detail: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { expanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text(filter.name).font(.body.weight(.medium)).foregroundStyle(Theme.label)
                    Spacer(minLength: 12)
                    if let detail, !expanded {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(filter.name)
            .accessibilityValue(detail ?? "")
            .accessibilityHint(expanded ? "Hides the options" : "Shows the options")
            if expanded {
                content()
            }
        }
    }

    /// The chosen sort option, shown beside a closed Sort row.
    private var sortDetail: String? {
        guard let sort = filter.sort, filter.values.indices.contains(sort.index) else { return nil }
        return filter.values[sort.index]
    }

    /// How many of a closed group's options are set.
    private var groupDetail: String? {
        let set = filter.filters.filter { child in
            switch child.kind {
            case .checkbox: child.checked
            case .tristate: child.state != 0
            case .text: !child.text.isEmpty
            default: false
            }
        }.count
        return set > 0 ? "\(set) selected" : nil
    }

    /// mihon's sort rows: an arrow beside the chosen one shows its direction; tapping it again flips it.
    private var sortOptions: some View {
        ForEach(filter.values.indices, id: \.self) { index in
            let chosen = filter.sort?.index == index
            Button { filter.chooseSort(index) } label: {
                HStack(spacing: 14) {
                    Image(systemName: filter.sort?.ascending == true ? "arrow.up" : "arrow.down")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 24)
                        .opacity(chosen ? 1 : 0)
                    Text(filter.values[index]).font(.body).foregroundStyle(Theme.label)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(filter.values[index])
            .accessibilityValue(chosen ? (filter.sort?.ascending == true ? "Ascending" : "Descending") : "")
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }

    private var children: some View {
        ForEach(filter.filters.indices, id: \.self) { index in
            AnyView(SourceFilterRow(filter: child(index)))
        }
    }

    private func child(_ index: Int) -> Binding<SourceFilter> {
        Binding(
            get: { filter.filters.indices.contains(index) ? filter.filters[index] : SourceFilter(kind: .other, name: "") },
            set: { if filter.filters.indices.contains(index) { filter.filters[index] = $0 } }
        )
    }
}

/// A check box for CheckBox and TriState filters: empty, accent with a check (included), red with a cross (excluded).
private struct FilterBox: View {
    let state: TriFilter

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(fill)
            .frame(width: 22, height: 22)
            .overlay {
                switch state {
                case .any:
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color(.tertiaryLabel), lineWidth: 2)
                case .include:
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.onAccent)
                case .exclude:
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                }
            }
            .accessibilityHidden(true)
    }

    private var fill: Color {
        switch state {
        case .any: .clear
        case .include: Theme.accent
        case .exclude: .red
        }
    }
}
