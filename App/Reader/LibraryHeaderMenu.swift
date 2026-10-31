import SwiftUI

/// UX 16: the one button in Library's header. A tap grows the glass pill leftwards from 44 to 206 points and shows
/// History, Updates, Search and Filter; the ☰ becomes × and closes it again. Icons that are hidden are not in the
/// view tree, so they are not focusable while the pill is closed.
struct LibraryHeaderMenu: View {
    @Binding var isOpen: Bool
    /// Shows the badge dot on ☰ (and on the bell once open).
    var hasNewChapters: Bool
    var filterCount: Int
    var history: () -> Void
    var updates: () -> Void
    var search: () -> Void
    var filter: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let closedWidth: CGFloat = 44
    static let openWidth: CGFloat = 206
    private static let iconWidth: CGFloat = 40
    /// 0.42s on cubic-bezier(0.32, 0.72, 0, 1), as a spring.
    static let grow = Animation.spring(response: 0.42, dampingFraction: 0.86)

    var body: some View {
        // The toolbar item keeps the open width, so the bar does not re-layout while the pill animates.
        // Only the pill itself takes taps; the space to its left is empty.
        pill.frame(width: Self.openWidth, height: Self.closedWidth, alignment: .trailing)
    }

    private var pill: some View {
        HStack(spacing: 0) {
            if isOpen {
                Group {
                    icon("clock", label: "History", action: history)
                    icon("bell", label: "Updates", dot: hasNewChapters, value: hasNewChapters ? "New chapters" : "", action: updates)
                    icon("magnifyingglass", label: "Search", action: search)
                    icon(
                        "line.3.horizontal.decrease", label: "Filter", dot: filterCount > 0,
                        value: filterCount > 0 ? "\(filterCount) filters" : "No filters", action: filter
                    )
                }
                .transition(iconTransition)
            }
            toggle
        }
        // 4 × 40 + 44 + 1pt each side = 206 open; closed, the 44pt toggle is the whole pill.
        .padding(.horizontal, isOpen ? 1 : 0)
        .frame(width: isOpen ? Self.openWidth : Self.closedWidth, height: Self.closedWidth, alignment: .trailing)
        .clipShape(Capsule())
        .modifier(HeaderGlass())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-header-menu")
    }

    /// Icons fade in over 0.25s and slide 16pt into place. Reduce Motion keeps the fade only.
    private var iconTransition: AnyTransition {
        if reduceMotion { return .opacity.animation(.easeInOut(duration: 0.2)) }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: 16)).animation(.easeOut(duration: 0.25).delay(0.05)),
            removal: .opacity.combined(with: .offset(x: 16)).animation(.easeIn(duration: 0.15))
        )
    }

    private var toggle: some View {
        Button { set(!isOpen) } label: {
            ZStack {
                if isOpen {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold))
                } else {
                    MenuLines()
                        .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 24, height: 24)
                }
            }
            .foregroundStyle(Theme.label)
            .frame(width: Self.closedWidth, height: Self.closedWidth)
            .contentShape(Circle())
            .overlay(alignment: .topTrailing) {
                if hasNewChapters, !isOpen {
                    BadgeDot(ring: Theme.headerBadgeRing).padding(7)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOpen ? "Close menu" : "History, updates, search and filter")
        .accessibilityValue(toggleValue)
        .accessibilityIdentifier("library-menu")
    }

    /// The aria-expanded equivalent, plus the badge for VoiceOver while closed.
    private var toggleValue: String {
        if isOpen { return "Expanded" }
        return hasNewChapters ? "Collapsed, new chapters" : "Collapsed"
    }

    private func set(_ open: Bool) {
        if reduceMotion {
            isOpen = open
        } else {
            withAnimation(Self.grow) { isOpen = open }
        }
    }

    private func icon(_ symbol: String, label: String, dot: Bool = false, value: String = "", action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Theme.label)
                .frame(width: Self.iconWidth, height: Self.closedWidth)
                .contentShape(Rectangle())
                .overlay(alignment: .topTrailing) {
                    if dot { BadgeDot(ring: Theme.headerBadgeRing).padding(.top, 8).padding(.trailing, 5) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

/// Three lines, the last one shorter: M4 7h16 M4 12h16 M4 17h10 in a 24-point box.
private struct MenuLines: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 24
        var path = Path()
        for (y, length) in [(7.0, 16.0), (12.0, 16.0), (17.0, 10.0)] {
            path.move(to: CGPoint(x: rect.minX + 4 * unit, y: rect.minY + y * unit))
            path.addLine(to: CGPoint(x: rect.minX + (4 + length) * unit, y: rect.minY + y * unit))
        }
        return path
    }
}

/// An 8pt accent dot with a 2pt ring in the surface it sits on.
struct BadgeDot: View {
    var ring: Color

    var body: some View {
        Circle()
            .fill(Theme.accent)
            .frame(width: 8, height: 8)
            .overlay { Circle().strokeBorder(ring, lineWidth: 2).frame(width: 12, height: 12) }
            .accessibilityHidden(true)
    }
}

/// Liquid Glass gets the system glass; Classic draws rgba(44,44,46,0.88) over a blur with a 1pt white 8% border.
private struct HeaderGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *), Theme.usesGlass {
            GlassEffectContainer {
                content.glassEffect(.regular.interactive(), in: Capsule())
            }
        } else {
            content
                .background(Theme.headerMenuFill, in: Capsule())
                .background(.ultraThinMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(Theme.tabBarBorder) }
        }
    }
}
