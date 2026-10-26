import SwiftUI

/// Look shared by the Library and series screens (Figma "UI v3").
enum Theme {
    static let coverRadius: CGFloat = 8
    /// Same indigo as the AccentColor asset; set explicitly because the asset alone left the tab bar and toolbars system blue.
    static let indigo = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.490, green: 0.478, blue: 1, alpha: 1) : UIColor(red: 0.345, green: 0.337, blue: 0.839, alpha: 1) })
}

/// "2 | 48": an accent half (e.g. pages left) next to a dark half (the total). The accent half is optional.
struct CoverBadge: View {
    var highlight: Int?
    let total: Int

    var body: some View {
        HStack(spacing: 0) {
            if let highlight {
                Text("\(highlight)").padding(.horizontal, 5).frame(maxHeight: .infinity).background(Color.accentColor)
            }
            Text("\(total)").padding(.horizontal, 5).frame(maxHeight: .infinity).background(.black.opacity(0.7))
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(.white)
        .frame(height: 20)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// White title over a dark fade at the bottom of a cover.
struct CoverTitleOverlay: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .padding(8)
            .padding(.top, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            }
    }
}

/// Colored rounded-square icon used in the Browse and More rows.
struct IconTile: View {
    let systemName: String
    let color: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }
}
