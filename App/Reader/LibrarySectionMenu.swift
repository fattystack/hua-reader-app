import ReaderCore
import SwiftUI

/// The Library's title with Light novels on: the side showing in large type with a chevron. A tap drops
/// `LibrarySectionDropdown` under it, and the chevron turns over while it is open.
struct LibrarySectionTitle: View {
    let section: ContentType
    let isOpen: Bool
    let toggle: () -> Void
    /// The title's frame in the window, so the dropdown can hang from it.
    let onFrame: (CGRect) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .center, spacing: 6) {
                Text(section.label)
                    .font(.largeTitle.bold())
                    .foregroundStyle(Theme.label)
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.secondary)
                    .rotationEffect(.degrees(isOpen && !reduceMotion ? -180 : 0))
                    .animation(reduceMotion ? nil : LibraryHeaderMenu.grow, value: isOpen)
            }
            .lineLimit(1)
            // The ☰ pill keeps 206pt on the right, so the title stops growing a step above the default size.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onFrame($0) }
        .accessibilityLabel("Library")
        .accessibilityValue(section.label)
        .accessibilityHint("Switches between manga and novels")
        .accessibilityIdentifier("library-section")
    }
}

/// Hangs from the Library's title in place of a system menu: a card on the app's own surfaces with a row for Manga and
/// one for Novels, each with how many series it holds. The side showing sits on the raised surface with an amber icon and
/// check, the way the category pills mark theirs. A tap on a row switches sides; a tap anywhere else closes it.
///
/// Lay it over the whole NavigationStack, so the card draws over the bar and the content and the tap that closes it can
/// land anywhere on the screen, the title included. Closed, it draws nothing and takes no touches.
struct LibrarySectionDropdown: View {
    let isOpen: Bool
    let section: ContentType
    /// Series on each side, for the line under its name.
    let counts: [ContentType: Int]
    /// The title's frame in the window; zero until it has been measured.
    let anchor: CGRect
    let pick: (ContentType) -> Void
    let close: () -> Void

    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 248
    private static let padding: CGFloat = 6
    private static let rowRadius: CGFloat = 12
    /// Space between the bottom of the title and the top of the card.
    private static let gap: CGFloat = 8

    var body: some View {
        ZStack {
            if isOpen {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
            }
            GeometryReader { proxy in
                let frame = proxy.frame(in: .global)
                let position = origin(in: frame)
                // The card is the only thing inserted, so it grows from its own corner rather than the screen's.
                ZStack(alignment: .topLeading) {
                    if isOpen { card.transition(cardTransition) }
                }
                .frame(width: max(0, min(Self.width, frame.width - position.x - 12)), alignment: .topLeading)
                .padding(.leading, position.x)
                .padding(.top, position.y)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .allowsHitTesting(isOpen)
        .sensoryFeedback(.selection, trigger: section) { _, _ in hapticsEnabled }
    }

    /// Under the title, its leading edge in line with the title's. The title and this view are both measured in the window.
    /// Unmeasured, the card sits where the title usually ends.
    private func origin(in frame: CGRect) -> CGPoint {
        guard anchor.width > 0, anchor.maxY > frame.minY else { return CGPoint(x: 16, y: 60) }
        return CGPoint(x: max(12, anchor.minX - frame.minX), y: anchor.maxY - frame.minY + Self.gap)
    }

    private var cardTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .scale(scale: 0.9, anchor: .topLeading).combined(with: .opacity)
    }

    private var card: some View {
        VStack(spacing: 2) {
            ForEach(ContentType.allCases) { row($0) }
        }
        .padding(Self.padding)
        .background(Theme.groupedRow, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.tabBarBorder)
        }
        .shadow(color: Theme.tabBarShadow, radius: 24, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .accessibilityIdentifier("library-section-dropdown")
    }

    private func row(_ type: ContentType) -> some View {
        let selected = type == section
        let shape = RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous)
        return Button { pick(type) } label: {
            HStack(spacing: 12) {
                Image(systemName: type.librarySymbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(selected ? Theme.accent : Theme.secondary)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(type.label)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.label)
                    Text(countText(type))
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .background(selected ? Theme.raised : Color.clear, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(SectionRowStyle(radius: Self.rowRadius))
        .accessibilityLabel(type.label)
        .accessibilityValue(countText(type))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func countText(_ type: ContentType) -> String {
        let count = counts[type] ?? 0
        switch type {
        case .manga: return count == 0 ? "No manga yet" : "\(count) series"
        case .novel: return count == 0 ? "No novels yet" : count == 1 ? "1 novel" : "\(count) novels"
        }
    }
}

/// A dropdown row lights up a little while pressed, over the raised fill when it is the side showing.
private struct SectionRowStyle: ButtonStyle {
    let radius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Theme.label.opacity(configuration.isPressed ? 0.08 : 0))
                .allowsHitTesting(false)
        }
    }
}

extension ContentType {
    /// The side's symbol in the Library: its dropdown rows and the message on an empty side.
    var librarySymbol: String {
        switch self {
        case .manga: "books.vertical"
        case .novel: "text.book.closed"
        }
    }
}
