import SwiftUI

/// Look shared by the Library and series screens (Figma "UI v3").
enum Theme {
    static let coverRadius: CGFloat = 8
    /// Same indigo as the AccentColor asset; set explicitly because the asset alone left the tab bar and toolbars system blue.
    static let indigo = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.490, green: 0.478, blue: 1, alpha: 1) : UIColor(red: 0.345, green: 0.337, blue: 0.839, alpha: 1) })
    /// #5856D6 in both appearances: the cover badge sits on artwork, not on a themed background.
    static let brandIndigo = Color(red: 0.345, green: 0.337, blue: 0.839)

    /// Liquid Glass is on from iOS 26 unless the app opts out with `UIDesignRequiresCompatibility`.
    /// Call sites still need `#available(iOS 26, *)` to reach the glass APIs.
    static var usesGlass: Bool {
        guard #available(iOS 26, *) else { return false }
        return Bundle.main.object(forInfoDictionaryKey: "UIDesignRequiresCompatibility") as? Bool != true
    }
}

/// "2 | 48": an indigo half (e.g. unread chapters) next to a dark half (the total). The indigo half is optional.
struct CoverBadge: View {
    var highlight: Int?
    let total: Int

    var body: some View {
        HStack(spacing: 0) {
            if let highlight { segment(highlight, fill: Theme.brandIndigo) }
            segment(total, fill: Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255).opacity(0.82))
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityHidden(true)
    }

    private func segment(_ value: Int, fill: Color) -> some View {
        Text("\(value)")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .frame(minHeight: 18)
            .background(fill)
    }
}

/// White title over a dark fade at the bottom of a cover.
struct CoverTitleOverlay: View {
    let title: String
    @ScaledMetric(relativeTo: .footnote) private var fontSize: CGFloat = 12.5

    var body: some View {
        Text(title)
            .font(.system(size: fontSize, weight: .semibold))
            .tracking(-0.1)
            .foregroundStyle(.white)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .padding(8)
            .padding(.top, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
            }
    }
}

/// Small colored initial used on a Browse source row. The color is stable for a name.
struct SourceInitialTile: View {
    let name: String

    private static let palette: [Color] = [
        Color(red: 255 / 255, green: 103 / 255, blue: 64 / 255),
        Color(red: 46 / 255, green: 107 / 255, blue: 255 / 255),
        Color(red: 43 / 255, green: 147 / 255, blue: 72 / 255),
        Color(red: 138 / 255, green: 92 / 255, blue: 246 / 255),
        Color(red: 224 / 255, green: 161 / 255, blue: 0),
    ]

    private var letter: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.first ?? "?").uppercased()
    }

    private var fill: Color {
        let hash = name.unicodeScalars.reduce(0) { partial, scalar in
            (partial &* 33 &+ Int(scalar.value)) % 10_000
        }
        return Self.palette[abs(hash) % Self.palette.count]
    }

    var body: some View {
        Text(letter)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A v3 list section header: small and uppercase on screen, sentence case for VoiceOver and UI tests.
struct ListHeader: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.footnote)
            .textCase(.uppercase)
            .accessibilityLabel(title)
    }
}
