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
    @ScaledMetric(relativeTo: .subheadline) private var chipFont: CGFloat = 14
    @AppStorage(Labs.novelsKey) private var novels = false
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
        VStack(spacing: 0) {
            header
            Picker("Library options", selection: $tab) {
                ForEach(SheetTab.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16)
            .padding(.top, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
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
                    // The glass header has no Reset button, so it lives at the bottom of every tab.
                    if Theme.usesGlass { resetRow }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .padding(.top, 13)
    }

    /// Glass: round close and confirm buttons around the title. Classic: Reset, title, Done. Edits apply live, so both confirm and close just dismiss.
    @ViewBuilder
    private var header: some View {
        if #available(iOS 26, *), Theme.usesGlass {
            HStack {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel("Close")
                Spacer(minLength: 0)
                Text("Library").font(.headline)
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 44, height: 44)
                        .background(Theme.accent, in: Circle())
                }
                .accessibilityLabel("Done")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        } else {
            HStack {
                Button("Reset", action: reset)
                    .fontWeight(.regular)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                Text("Library")
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                    .frame(maxWidth: .infinity)
                Button("Done", action: close)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 16)
            .padding(.vertical, 3)
        }
    }

    private var resetRow: some View {
        Button("Reset", action: reset)
            .font(.callout)
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(groupFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .padding(.top, 20)
            .accessibilityHint("Clears filters and sort")
    }

    private var filterTab: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                triRow("Unread", state.filters.unread) { update { $0.filters.unread = $0.filters.unread.cycled } }
                divider
                triRow("Downloaded", state.filters.downloaded) { update { $0.filters.downloaded = $0.filters.downloaded.cycled } }
                divider
                triRow("Started", state.filters.started) { update { $0.filters.started = $0.filters.started.cycled } }
            }
            .background(groupFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .padding(.top, 20)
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
            if novels || !state.filters.types.isEmpty {
                sectionTitle("Type")
                chipGroup {
                    ForEach(ContentType.allCases) { type in
                        chip(type.label, on: state.filters.types.contains(type)) {
                            update { filters in
                                if filters.filters.types.contains(type) {
                                    filters.filters.types.remove(type)
                                } else {
                                    filters.filters.types.insert(type)
                                }
                            }
                        }
                    }
                }
            }
            footnote("Tap a box once to include, twice to exclude. Filters apply to every series in every category.")
        }
    }

    private var sortTab: some View {
        VStack(alignment: .leading, spacing: 0) {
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
                            Text(sort.label).font(.callout)
                            Spacer()
                            if state.ordering.sort == sort {
                                Text(state.ordering.reversed ? "↑" : "↓")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Theme.accent)
                                    .accessibilityLabel(state.ordering.reversed ? "Reversed" : "Default order")
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 46)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(state.ordering.sort == sort ? .isSelected : [])
                }
            }
            .background(groupFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .padding(.top, 20)
            footnote("Tap the selected sort again to reverse it.")
        }
    }

    private var displayTab: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("Layout", selection: binding(\.display.grid)) {
                Text("Grid").tag(true)
                Text("List").tag(false)
            }
            .pickerStyle(.segmented)
            .padding(.top, 4)
            sectionTitle("Badges")
            VStack(spacing: 0) {
                toggleRow("Unread / total chapters", binding(\.display.showUnreadBadge))
                divider
                toggleRow("Downloaded", binding(\.display.showDownloadBadge))
                divider
                toggleRow("Source", binding(\.display.showSourceBadge))
            }
            .background(groupFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            sectionTitle("Tabs")
            VStack(spacing: 0) {
                toggleRow("Show counts on category tabs", binding(\.display.showTabCounts))
            }
            .background(groupFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
    }

    private func triRow(_ title: String, _ filter: TriFilter, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.callout)
                Spacer()
                TriBox(filter: filter)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(filter == .include ? "Included" : filter == .exclude ? "Excluded" : "Off")
        .accessibilityHint("Tap to include, again to exclude, again to clear")
    }

    private func toggleRow(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .font(.callout)
            .padding(.horizontal, 16)
            .frame(minHeight: 46)
    }

    private func chipGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        // Each chip is a 44pt tap target around a 32pt pill; the negative rows and padding give the 8pt gaps back.
        ChipWrap(rowSpacing: -4) { content() }
            .padding(.vertical, -6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: chipFont, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 32)
                .foregroundStyle(on ? Theme.background : Theme.label)
                .background(on ? Theme.label : Color(.tertiarySystemFill), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var divider: some View {
        Rectangle().fill(Color(.separator)).frame(height: 0.5).padding(.leading, 16)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.footnote)
            .tracking(0.2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 7)
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 7)
    }

    /// White (dark gray in dark mode) cards on the grouped sheet background.
    private var groupFill: Color { Color(.secondarySystemGroupedBackground) }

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
                        .strokeBorder(Color(.tertiaryLabel), lineWidth: 2)
                case .include:
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.background)
                case .exclude:
                    Image(systemName: "xmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(.white)
                }
            }
            .accessibilityHidden(true)
    }

    private var fill: Color {
        switch filter {
        case .any: .clear
        case .include: Theme.label
        case .exclude: .red
        }
    }
}

/// Chips wrap onto the next line instead of scrolling off the sheet.
private struct ChipWrap: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        let height = rows(sizes(subviews), width: width).map(\.height).reduce(0, +)
            + rowSpacing * CGFloat(max(rows(sizes(subviews), width: width).count - 1, 0))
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
            y += row.height + rowSpacing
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

/// Figma: #F2F2F7 sheet, radius 38 with Liquid Glass and 12 in classic.
struct LibrarySheetChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .presentationBackground(Color(.systemGroupedBackground))
            .presentationCornerRadius(Theme.usesGlass ? 38 : 12)
    }
}
