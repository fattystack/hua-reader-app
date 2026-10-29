import ReaderCore
import SwiftUI

/// Sheets use spring(duration: 0.4, bounce: 0.1). Reduce Motion keeps the system sheet, with no custom movement.
enum ReaderMotion {
    static let sheetDuration = 0.4
    static let sheetBounce = 0.1

    static func sheet(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(duration: sheetDuration, bounce: sheetBounce)
    }
}

/// Filter, sort and display for the library, in one sheet. Edits apply immediately so the grid behind the sheet updates.
struct LibraryOptionsSheet: View {
    let state: LibraryScreenState
    let onChange: (LibraryScreenState) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab = SheetTab.filter

    private enum SheetTab: String, CaseIterable, Identifiable {
        case filter, sort, display
        var id: String { rawValue }
        var title: String {
            switch self {
            case .filter: "Filter"
            case .sort: "Sort"
            case .display: "Display"
            }
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("Reset", action: reset)
                    .fontWeight(.regular)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Library")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                Button("Done", action: close)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.accentColor)
            Picker("Library options", selection: $tab) {
                ForEach(SheetTab.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            ScrollView {
                Group {
                    switch tab {
                    case .filter: filterTab
                    case .sort: sortTab
                    case .display: displayTab
                    }
                }
                .id(tab)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: tab)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var filterTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 0) {
                triRow("Unread", state.filters.unread) { update { $0.filters.unread = $0.filters.unread.cycled } }
                divider
                triRow("Downloaded", state.filters.downloaded) { update { $0.filters.downloaded = $0.filters.downloaded.cycled } }
                divider
                triRow("Started", state.filters.started) { update { $0.filters.started = $0.filters.started.cycled } }
            }
            .background(groupFill, in: RoundedRectangle(cornerRadius: groupRadius, style: .continuous))
            sectionTitle("Status")
            chipGroup {
                ForEach(SeriesStatus.allCases) { status in
                    chip(status.label, on: state.filters.statuses.contains(status)) {
                        update { filters in
                            if filters.filters.statuses.contains(status) {
                                filters.filters.statuses.remove(status)
                            } else {
                                filters.filters.statuses.insert(status)
                            }
                        }
                    }
                }
            }
            sectionTitle("Source")
            chipGroup {
                ForEach(LibrarySourceKind.allCases) { source in
                    chip(source.label, on: state.filters.sources.contains(source)) {
                        update { filters in
                            if filters.filters.sources.contains(source) {
                                filters.filters.sources.remove(source)
                            } else {
                                filters.filters.sources.insert(source)
                            }
                        }
                    }
                }
            }
            Text("Tap a box once to include, twice to exclude. Filters apply to every series in every category.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 24)
    }

    private var sortTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                ForEach(Array(SeriesSort.allCases.enumerated()), id: \.element.id) { index, sort in
                    if index > 0 { divider }
                    Button {
                        update { state in
                            if state.ordering.sort == sort {
                                state.ordering.reversed.toggle()
                            } else {
                                state.ordering = LibraryOrdering(sort: sort, reversed: false)
                            }
                        }
                    } label: {
                        HStack {
                            Text(sort.label)
                            Spacer()
                            if state.ordering.sort == sort {
                                Text(state.ordering.reversed ? "↑" : "↓")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityLabel(state.ordering.reversed ? "Reversed" : "Default order")
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(state.ordering.sort == sort ? .isSelected : [])
                }
            }
            .background(groupFill, in: RoundedRectangle(cornerRadius: groupRadius, style: .continuous))
            Text("Tap the selected sort again to reverse it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.bottom, 24)
    }

    private var displayTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Layout", selection: binding(\.display.grid)) {
                Text("Grid").tag(true)
                Text("List").tag(false)
            }
            .pickerStyle(.segmented)
            sectionTitle("Badges")
            VStack(spacing: 0) {
                toggleRow("Unread / total chapters", binding(\.display.showUnreadBadge))
                divider
                toggleRow("Downloaded", binding(\.display.showDownloadBadge))
                divider
                toggleRow("Source", binding(\.display.showSourceBadge))
            }
            .background(groupFill, in: RoundedRectangle(cornerRadius: groupRadius, style: .continuous))
            sectionTitle("Tabs")
            VStack(spacing: 0) {
                toggleRow("Show counts on category tabs", binding(\.display.showTabCounts))
            }
            .background(groupFill, in: RoundedRectangle(cornerRadius: groupRadius, style: .continuous))
        }
        .padding(.bottom, 24)
    }

    private func triRow(_ title: String, _ filter: TriFilter, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                TriBox(filter: filter)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(filter == .include ? "Included" : filter == .exclude ? "Excluded" : "Off")
        .accessibilityHint("Tap to include, again to exclude, again to clear")
    }

    private func toggleRow(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
    }

    private func chipGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ChipWrap { content() }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(groupFill, in: RoundedRectangle(cornerRadius: groupRadius, style: .continuous))
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 13)
                .frame(minHeight: 34)
                .background(on ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
                .foregroundStyle(on ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var divider: some View {
        Rectangle().fill(Color(.separator)).frame(height: 0.5).padding(.leading, 16)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.leading, 6)
    }

    /// A grouped fill that stays visible on both the light and dark sheet.
    private var groupFill: Color { Color(.secondarySystemFill) }

    private var groupRadius: CGFloat {
        if #available(iOS 26, *) { 22 } else { 12 }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<LibraryScreenState, T>) -> Binding<T> {
        Binding(
            get: { state[keyPath: keyPath] },
            set: { newValue in
                var next = state
                next[keyPath: keyPath] = newValue
                onChange(next)
            }
        )
    }

    private func update(_ body: (inout LibraryScreenState) -> Void) {
        var next = state
        body(&next)
        onChange(next)
    }

    /// Puts the filters and sort back to their defaults and keeps the grid or list choice.
    private func reset() {
        var next = LibraryScreenState.standard
        next.display.grid = state.display.grid
        onChange(next)
    }

    private func close() {
        if reduceMotion {
            dismiss()
        } else {
            withAnimation(ReaderMotion.sheet(reduceMotion: false)) { dismiss() }
        }
    }
}

private struct TriBox: View {
    let filter: TriFilter

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(fill)
            .frame(width: 24, height: 24)
            .overlay {
                switch filter {
                case .any:
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.45), lineWidth: 2)
                case .include:
                    Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                case .exclude:
                    Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(.white)
                }
            }
            .accessibilityHidden(true)
    }

    private var fill: Color {
        switch filter {
        case .any: .clear
        case .include: Color.accentColor
        case .exclude: .red
        }
    }
}

/// Chips wrap onto the next line instead of scrolling off the sheet.
private struct ChipWrap: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        let height = rows(sizes(subviews), width: width).map(\.height).reduce(0, +)
            + spacing * CGFloat(max(rows(sizes(subviews), width: width).count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let measured = sizes(subviews)
        var origins = Array(repeating: CGPoint.zero, count: measured.count)
        var y = bounds.minY
        for row in rows(measured, width: bounds.width) {
            var x = bounds.minX
            for item in row.items {
                origins[item.offset] = CGPoint(x: x, y: y)
                x += item.size.width + spacing
            }
            y += row.height + spacing
        }
        for (offset, subview) in subviews.enumerated() {
            guard offset < origins.count else { continue }
            subview.place(
                at: origins[offset],
                proposal: ProposedViewSize(width: measured[offset].width, height: measured[offset].height)
            )
        }
    }

    private struct Item {
        var offset: Int
        var size: CGSize
    }

    private struct Row {
        var items: [Item]
        var height: CGFloat
    }

    private func sizes(_ subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    private func rows(_ sizes: [CGSize], width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current: [Item] = []
        var x: CGFloat = 0
        var height: CGFloat = 0
        for (offset, size) in sizes.enumerated() {
            if !current.isEmpty, x + size.width > width, width > 0 {
                rows.append(Row(items: current, height: height))
                current = []
                x = 0
                height = 0
            }
            current.append(Item(offset: offset, size: size))
            x += size.width + spacing
            height = max(height, size.height)
        }
        if !current.isEmpty { rows.append(Row(items: current, height: height)) }
        return rows
    }
}

struct LibrarySheetChrome: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .presentationBackground(.ultraThinMaterial)
                .presentationCornerRadius(34)
        } else {
            content
        }
    }
}
