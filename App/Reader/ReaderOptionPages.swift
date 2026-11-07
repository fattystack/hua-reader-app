import ReaderCore
import SwiftUI

// More > Reader: Mode, Direction, Scale and Tap zones each open a page of diagram cards.
// Every card draws what the option does to the screen, so the choice is made by looking rather than by name.

/// The paged direction to return to after Automatic, Vertical or Webtoon. Stored so leaving paged reading
/// and coming back keeps the direction the reader picked.
enum ReaderDefaultDirection {
    static let pagedLTRKey = "readerDefaultPagedLTR"

    /// The paged direction for a default mode: its own when it is paged, else the stored one.
    static func pagedLTR(mode: ReadingMode?, stored: Bool) -> Bool {
        switch mode {
        case .ltr: true
        case .rtl: false
        case .vertical, .verticalPaged, nil: stored
        }
    }
}

/// The Mode values shown in settings. Webtoon and Vertical map to the two vertical `ReadingMode`s.
enum ReaderLayoutChoice: Hashable, CaseIterable {
    case automatic, paged, vertical, webtoon

    init(_ mode: ReadingMode?) {
        switch mode {
        case .vertical: self = .webtoon
        case .verticalPaged: self = .vertical
        case .ltr, .rtl: self = .paged
        case nil: self = .automatic
        }
    }

    var label: String {
        switch self {
        case .automatic: "Automatic"
        case .paged: "Paged"
        case .vertical: "Vertical"
        case .webtoon: "Webtoon"
        }
    }

    var detail: String {
        switch self {
        case .automatic: "Picked for each series"
        case .paged: "One page at a time, swipe sideways"
        case .vertical: "Pages stacked, one screen at a time"
        case .webtoon: "One long strip with no gaps"
        }
    }
}

/// The Mode and Direction rows of More > Reader. Both write the stored default reading mode.
struct ReaderLayoutRows: View {
    @AppStorage(ReadingMode.defaultPreferenceKey) private var defaultModeRaw = "auto"
    @AppStorage(ReaderDefaultDirection.pagedLTRKey) private var pagedLTR = false

    var body: some View {
        ReaderOptionLink(title: "Mode", value: ReaderLayoutChoice(mode).label) {
            ReaderModeOptionsPage()
        }
        ReaderOptionLink(title: "Direction", value: directionLabel(ltr: directionLTR)) {
            ReaderDirectionOptionsPage()
        }
    }

    private var mode: ReadingMode? { ReadingMode(rawValue: defaultModeRaw) }

    private var directionLTR: Bool { ReaderDefaultDirection.pagedLTR(mode: mode, stored: pagedLTR) }
}

private func directionLabel(ltr: Bool) -> String { ltr ? "Left to right" : "Right to left" }

/// A settings row with its value in grey and a chevron. Opens `destination`.
struct ReaderOptionLink<Destination: View>: View {
    let title: String
    let value: String
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                Text(value).foregroundStyle(Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

// MARK: - Pages

/// More > Reader > Mode.
struct ReaderModeOptionsPage: View {
    @AppStorage(ReadingMode.defaultPreferenceKey) private var defaultModeRaw = "auto"
    @AppStorage(ReaderDefaultDirection.pagedLTRKey) private var pagedLTR = false

    private var mode: ReadingMode? { ReadingMode(rawValue: defaultModeRaw) }

    var body: some View {
        ReaderOptionGrid(
            title: "Mode",
            options: ReaderLayoutChoice.allCases,
            selection: Binding(get: { ReaderLayoutChoice(mode) }, set: { select($0) }),
            label: \.label,
            detail: \.detail,
            footer: "Automatic goes by each series' genres, language and page shapes: manhwa and webtoons scroll, manga reads right to left, comics left to right."
        ) { choice in
            ReaderModeDiagram(choice: choice, ltr: pagedDirectionLTR)
        }
    }

    private var pagedDirectionLTR: Bool { ReaderDefaultDirection.pagedLTR(mode: mode, stored: pagedLTR) }

    private func select(_ choice: ReaderLayoutChoice) {
        // Leaving paged reading remembers its direction for coming back. A default set before the
        // direction was stored, or restored from a backup, has nothing stored yet.
        if let mode, !mode.isVertical { pagedLTR = mode == .ltr }
        switch choice {
        case .automatic: defaultModeRaw = "auto"
        // Already paged keeps its direction; otherwise the one used last.
        case .paged: defaultModeRaw = (pagedDirectionLTR ? ReadingMode.ltr : .rtl).rawValue
        case .vertical: defaultModeRaw = ReadingMode.verticalPaged.rawValue
        case .webtoon: defaultModeRaw = ReadingMode.vertical.rawValue
        }
    }
}

/// More > Reader > Direction. Picking a direction makes the default paged in that direction.
struct ReaderDirectionOptionsPage: View {
    @AppStorage(ReadingMode.defaultPreferenceKey) private var defaultModeRaw = "auto"
    @AppStorage(ReaderDefaultDirection.pagedLTRKey) private var pagedLTR = false

    private var mode: ReadingMode? { ReadingMode(rawValue: defaultModeRaw) }

    private var ltr: Bool { ReaderDefaultDirection.pagedLTR(mode: mode, stored: pagedLTR) }

    var body: some View {
        ReaderOptionGrid(
            title: "Direction",
            options: [false, true],
            selection: Binding(
                get: { ltr },
                set: { choice in
                    pagedLTR = choice
                    defaultModeRaw = (choice ? ReadingMode.ltr : .rtl).rawValue
                }
            ),
            label: { directionLabel(ltr: $0) },
            detail: { $0 ? "Comics. The next page is on the right" : "Manga. The next page is on the left" },
            footer: mode?.isVertical ?? true
                ? "Direction is for paged reading. Picking one sets Mode to Paged."
                : nil
        ) { choice in
            ReaderDirectionDiagram(ltr: choice)
        }
    }
}

/// More > Reader > Scale.
struct ReaderScaleOptionsPage: View {
    @AppStorage(ReaderScale.key) private var scale = ReaderScale.fitScreen

    var body: some View {
        ReaderOptionGrid(
            title: "Scale",
            options: ReaderScale.allCases,
            selection: $scale,
            label: \.label,
            detail: { scale in
                switch scale {
                case .fitScreen: "The whole page on screen"
                case .fitWidth: "Fills the width, tall pages scroll"
                case .original: "One page pixel per screen pixel"
                }
            },
            footer: "Scale applies to paged reading. Webtoon and Vertical always fit the width."
        ) { scale in
            ReaderScaleDiagram(scale: scale)
        }
    }
}

/// More > Reader > Tap zones. The diagrams follow the default direction, as the reader does.
struct ReaderTapZoneOptionsPage: View {
    @AppStorage(ReaderTapLayout.key) private var tapLayout = ReaderTapLayout.sides
    @AppStorage(ReadingMode.defaultPreferenceKey) private var defaultModeRaw = "auto"
    @AppStorage(ReaderDefaultDirection.pagedLTRKey) private var pagedLTR = false

    private var diagramMode: ReadingMode {
        let mode = ReadingMode(rawValue: defaultModeRaw)
        return mode ?? (ReaderDefaultDirection.pagedLTR(mode: mode, stored: pagedLTR) ? .ltr : .rtl)
    }

    var body: some View {
        ReaderOptionGrid(
            title: "Tap zones",
            options: ReaderTapLayout.allCases,
            selection: $tapLayout,
            label: \.label,
            detail: { layout in
                switch layout {
                case .sides: "Tap a side to turn, the middle for the menu"
                case .lShape: "Top goes back, bottom goes forward"
                case .off: "Every tap opens the menu. Swipe to turn"
                }
            },
            footer: diagramMode == .rtl
                ? "Shown for right to left: the next page is on the left. Left to right and vertical reading put it on the right."
                : "Right to left reading swaps the sides: the next page is on the left."
        ) { layout in
            ReaderTapZoneDiagram(layout: layout, mode: diagramMode)
        }
    }
}

// MARK: - Grid

/// A page of option cards, two to a row on iPhone. The selected card has an accent border and a checkmark.
struct ReaderOptionGrid<Value: Hashable, Diagram: View>: View {
    let title: String
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String
    let detail: (Value) -> String
    var footer: String? = nil
    @ViewBuilder var diagram: (Value) -> Diagram

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: 150), spacing: 12)] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(options, id: \.self) { option in
                        card(option)
                    }
                }
                if let footer {
                    Text(footer)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 16)
        }
        .background(Theme.groupedBackground)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func card(_ option: Value) -> some View {
        let selected = option == selection
        let shape = RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous)
        return Button {
            selection = option
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                diagram(option)
                    .frame(maxWidth: .infinity)
                    .frame(height: ReaderDiagram.height)
                    .accessibilityHidden(true)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(label(option))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.label)
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.body)
                        .foregroundStyle(selected ? Theme.accent : Theme.chevron)
                }
                Text(detail(option))
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                    // Every card keeps room for three lines, so cards in a row line up.
                    .lineLimit(3, reservesSpace: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(Theme.groupedRow, in: shape)
            .overlay { shape.strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 2) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(option))
        .accessibilityHint(detail(option))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Diagrams

/// Shared sizes and colours for the diagrams. A phone is 60 by 108, drawn in a 140 tall box.
enum ReaderDiagram {
    static let height: CGFloat = 140
    static let phone = CGSize(width: 60, height: 108)
    static let phoneRadius: CGFloat = 11
    static let bezel: CGFloat = 3

    static var outline: Color { Theme.tertiary }
    static var screen: Color { Theme.groupedBackground }
    static var page: Color { Theme.raised }
    static var ink: Color { Theme.secondary.opacity(0.55) }
    static var accent: Color { Theme.accent }

    /// The phone's screen, inside the bezel.
    static var screenSize: CGSize { CGSize(width: phone.width - bezel * 2, height: phone.height - bezel * 2) }
}

/// An outlined phone. `content` is drawn on the screen, clipped to it, in screen coordinates.
private struct DiagramPhone<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let screenShape = RoundedRectangle(cornerRadius: ReaderDiagram.phoneRadius - ReaderDiagram.bezel, style: .continuous)
        ZStack {
            ReaderDiagram.screen
            content
        }
        .frame(width: ReaderDiagram.screenSize.width, height: ReaderDiagram.screenSize.height)
        .clipShape(screenShape)
        .padding(ReaderDiagram.bezel)
        .overlay {
            RoundedRectangle(cornerRadius: ReaderDiagram.phoneRadius, style: .continuous)
                .strokeBorder(ReaderDiagram.outline, lineWidth: 2)
        }
    }
}

/// A comic page: a few panels on a light sheet, or a big page number.
private struct DiagramPage: View {
    var number: Int? = nil
    var highlighted = false

    var body: some View {
        GeometryReader { geo in
            let gap = max(2, geo.size.width * 0.07)
            ZStack {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(ReaderDiagram.page)
                if let number {
                    Text("\(number)")
                        .font(.system(size: min(geo.size.width, geo.size.height) * 0.42, weight: .bold, design: .rounded))
                        .foregroundStyle(highlighted ? ReaderDiagram.accent : Theme.tertiary)
                } else {
                    VStack(spacing: gap) {
                        HStack(spacing: gap) {
                            panel
                            panel
                        }
                        panel
                        HStack(spacing: gap) {
                            panel.frame(width: (geo.size.width - gap * 3) * 0.35)
                            panel
                        }
                    }
                    .padding(gap)
                }
            }
            .overlay {
                if highlighted {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(ReaderDiagram.accent, lineWidth: 1.5)
                }
            }
        }
    }

    private var panel: some View {
        RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(ReaderDiagram.ink)
    }
}

/// An arrow drawn beside a diagram, in the accent colour.
private struct DiagramArrow: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(ReaderDiagram.accent)
    }
}

/// Mode: what one screen of each layout looks like and which way it moves.
struct ReaderModeDiagram: View {
    let choice: ReaderLayoutChoice
    /// Paged direction, for the Paged arrow.
    let ltr: Bool

    private var screen: CGSize { ReaderDiagram.screenSize }

    var body: some View {
        switch choice {
        case .automatic:
            automatic
        case .paged:
            DiagramPhone {
                DiagramPage()
                    .frame(width: screen.width - 6, height: (screen.width - 6) * 1.45)
            }
            .overlay(alignment: ltr ? .trailing : .leading) {
                DiagramArrow(systemName: ltr ? "arrow.right" : "arrow.left")
                    .offset(x: ltr ? 22 : -22)
            }
        case .vertical:
            DiagramPhone {
                // A whole page per screen, the next one waiting below a gap.
                VStack(spacing: 8) {
                    DiagramPage().frame(width: screen.width - 10, height: screen.height - 30)
                    DiagramPage().frame(width: screen.width - 10, height: screen.height - 30)
                }
                .frame(height: screen.height, alignment: .top)
                .offset(y: 7)
            }
            .overlay(alignment: .trailing) { downArrow }
        case .webtoon:
            DiagramPhone {
                // One strip, edge to edge, running off the top and bottom.
                VStack(spacing: 0) {
                    stripPanel(height: 30)
                    stripPanel(height: 44)
                    stripPanel(height: 36)
                    stripPanel(height: 30)
                }
                .frame(width: screen.width)
                .offset(y: -12)
            }
            .overlay(alignment: .trailing) { downArrow }
        }
    }

    private var downArrow: some View {
        DiagramArrow(systemName: "arrow.down").offset(x: 22)
    }

    private func stripPanel(height: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(ReaderDiagram.page)
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(ReaderDiagram.ink)
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
        }
        .frame(height: height)
    }

    /// Three small layouts with a sparkle: the app picks one of them.
    private var automatic: some View {
        DiagramPhone {
            VStack(spacing: 8) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(ReaderDiagram.accent)
                HStack(spacing: 4) {
                    miniGlyph("arrow.left")
                    miniGlyph("arrow.right")
                    miniGlyph("arrow.down")
                }
            }
        }
    }

    private func miniGlyph(_ arrow: String) -> some View {
        VStack(spacing: 2) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(ReaderDiagram.page)
                .frame(width: 12, height: 17)
            Image(systemName: arrow)
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(Theme.tertiary)
        }
    }
}

/// Direction: pages numbered in reading order, with the way they turn.
struct ReaderDirectionDiagram: View {
    let ltr: Bool

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 5) {
                ForEach(order, id: \.self) { number in
                    DiagramPage(number: number, highlighted: number == 1)
                        .frame(width: 32, height: 46)
                }
            }
            HStack(spacing: 6) {
                if !ltr { DiagramArrow(systemName: "arrow.left") }
                Text(ltr ? "Start on the left" : "Start on the right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                if ltr { DiagramArrow(systemName: "arrow.right") }
            }
        }
    }

    private var order: [Int] { ltr ? [1, 2, 3] : [3, 2, 1] }
}

/// Scale: a tall page on the phone screen. The part beyond the screen is drawn faint.
struct ReaderScaleDiagram: View {
    let scale: ReaderScale

    private var screen: CGSize { ReaderDiagram.screenSize }
    /// Width over height of the example page: taller than the screen, so each scale looks different.
    private let pageAspect: CGFloat = 0.42

    private var pageSize: CGSize {
        switch scale {
        case .fitScreen:
            CGSize(width: screen.height * pageAspect, height: screen.height)
        case .fitWidth:
            CGSize(width: screen.width, height: screen.width / pageAspect)
        case .original:
            CGSize(width: screen.width * 0.66, height: screen.width * 0.66 / pageAspect)
        }
    }

    /// Top of the page, in screen coordinates. Original is smaller than the screen and sits in the middle.
    private var pageTop: CGFloat {
        scale == .original ? (screen.height - pageSize.height) / 2 : 0
    }

    var body: some View {
        let phone = ReaderDiagram.phone
        let bezel = ReaderDiagram.bezel
        let size = pageSize
        ZStack(alignment: .top) {
            // The whole page, faint, so what falls off the screen still shows.
            DiagramPage()
                .frame(width: size.width, height: size.height)
                .opacity(0.35)
                .offset(y: bezel + pageTop)
            DiagramPhone {
                DiagramPage()
                    .frame(width: size.width, height: size.height)
                    .frame(width: screen.width, height: screen.height, alignment: .top)
                    .offset(y: pageTop)
            }
            if scale == .original {
                Text("1:1")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(ReaderDiagram.accent)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Theme.groupedRow, in: Capsule())
                    .offset(y: phone.height + 6)
            }
        }
        .frame(width: phone.width, height: ReaderDiagram.height, alignment: .top)
        .overlay(alignment: .trailing) {
            if scale == .fitWidth {
                DiagramArrow(systemName: "arrow.down")
                    .offset(x: 22, y: 10)
            }
        }
    }
}

/// Tap zones: the screen split into its zones, from `ReaderTapZones`, the same rectangles the reader uses.
struct ReaderTapZoneDiagram: View {
    let layout: ReaderTapLayout
    let mode: ReadingMode

    var body: some View {
        let screen = ReaderDiagram.screenSize
        DiagramPhone {
            ZStack(alignment: .topLeading) {
                ForEach(Array(ReaderTapZones.zones(for: mode, layout: layout).enumerated()), id: \.offset) { _, zone in
                    let width = (zone.maxX - zone.minX) * screen.width
                    let height = (zone.maxY - zone.minY) * screen.height
                    ZStack {
                        Rectangle().fill(fill(zone.action))
                        Text(shortLabel(zone.action))
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(zone.action == .next ? Theme.onAccent : Theme.label)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 1)
                    }
                    .frame(width: width, height: height)
                    .overlay { Rectangle().strokeBorder(ReaderDiagram.screen, lineWidth: 1) }
                    .offset(x: zone.minX * screen.width, y: zone.minY * screen.height)
                }
            }
            .frame(width: screen.width, height: screen.height, alignment: .topLeading)
        }
    }

    private func fill(_ action: ReaderTapAction) -> Color {
        switch action {
        case .previous: Theme.secondary.opacity(0.45)
        case .menu: ReaderDiagram.page
        case .next: ReaderDiagram.accent.opacity(0.85)
        }
    }

    private func shortLabel(_ action: ReaderTapAction) -> String {
        switch action {
        case .previous: "Back"
        case .menu: "Menu"
        case .next: "Next"
        }
    }
}
