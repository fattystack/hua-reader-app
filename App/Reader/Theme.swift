import SwiftUI

/// v4 tokens. The dark values are the design's; each maps to a semantic color so light mode follows.
enum Theme {
    static let background = Color(.systemBackground)
    /// Inset grouped cards, search field, segmented track.
    static let surface = Color(.secondarySystemBackground)
    /// Icon tiles, selected pills, sheet cards.
    static let raised = Color(.systemGray5)
    static let separator = Color(.opaqueSeparator)
    static let label = Color(.label)
    /// Captions, read items, unselected pills.
    static let secondary = Color(.systemGray)
    /// Authors and sub-titles in bars.
    static let tertiary = adaptive(dark: 0xAEAEB2, light: 0x636366)
    /// Long body copy such as a synopsis: lighter than a label, brighter than a caption.
    static let bodyText = adaptive(dark: 0xC7C7CC, light: 0x3A3A3C)
    static let chevron = adaptive(dark: 0x636366, light: 0xC7C7CC)
    /// One primary action per screen, progress, unread dots. Keep it in step with the AccentColor asset.
    /// The light value keeps 4.5:1 against a white page and against `onAccent` text.
    static let accent = adaptive(dark: 0xFF7A45, light: 0xCC4A0C)
    static let onAccent = Color.black
    /// The dark-appearance accent as a fixed colour, for chrome that always sits on black: the chapter-end ring and the tap-zone hint.
    static let accentFixed = fixed(0xFF7A45)

    static let tabBarFill = adaptive(dark: 0x242426, light: 0xFFFFFF, alpha: 0.82)
    /// The Library header's glass pill: rgba(44,44,46,0.88) over a blur (UX 16).
    static let headerMenuFill = adaptive(dark: 0x2C2C2E, light: 0xFFFFFF, alpha: 0.88)
    /// The ring that lifts the badge dot off the header pill.
    static let headerBadgeRing = adaptive(dark: 0x2C2C2E, light: 0xFFFFFF)
    /// The chosen segment of an in-content segmented control (Updates): #3A3A3C on dark, white on light.
    static let segmentSelected = adaptive(dark: 0x3A3A3C, light: 0xFFFFFF)
    /// The unread pill on a Library cover: rgba(0,0,0,0.72), always over artwork.
    static let coverBadgeFill = Color.black.opacity(0.72)
    static let tabBarBorder = label.opacity(0.08)
    static let tabBarItem = adaptive(dark: 0xE5E5EA, light: 0x2C2C2E)
    static let tabBarPill = label.opacity(0.10)
    /// The fill is translucent, so the design's 50% would show through it on a light page.
    static let tabBarShadow = Color(UIColor { .black.withAlphaComponent($0.userInterfaceStyle == .dark ? 0.5 : 0.14) })

    // Reader chrome (UX 20). The reader forces a dark scheme on its bars and sheet, so these are fixed dark values.
    /// Full-width top bar: rgba(20,20,22,0.86) over a blur.
    static let readerTopBarFill = fixed(0x141416, alpha: 0.86)
    /// The floating control pill: rgba(28,28,30,0.88) over a blur.
    static let readerPillFill = fixed(0x1C1C1E, alpha: 0.88)
    /// The settings sheet: rgba(28,28,30,0.96) over a blur.
    static let readerSheetFill = fixed(0x1C1C1E, alpha: 0.96)
    /// The 44pt round buttons in both bars.
    static let readerButtonFill = Color.white.opacity(0.10)
    static let readerBarBorder = Color.white.opacity(0.08)
    static let readerBarShadow = Color.black.opacity(0.5)
    /// Slider track, grabber, hairlines and the selected segment.
    static let readerTrack = fixed(0x48484A)
    /// Mode tiles, the settings card and the chapter buttons.
    static let readerTile = fixed(0x2C2C2E)
    static let readerTileSelected = fixed(0x3A3A3C)
    /// The segmented control's track inside a card.
    static let readerSegmentTrack = fixed(0x1C1C1E)
    /// The sheet footer and the small sun.
    static let readerFootnote = fixed(0x8E8E93)
    /// Sub-titles in the reader bars.
    static let readerSubtitle = fixed(0xAEAEB2)

    /// In-content section titles. Hierarchy comes from size and colour, so the weight stops at semibold and there is no tracking.
    static let sectionHeader = Font.title3.weight(.semibold)
    static let row = Font.callout
    static let caption = Font.footnote
    /// Sentence-case label above an inset group, as on More.
    static let groupHeader = Font.footnote.weight(.medium)

    /// Side margin of every screen.
    static let margin: CGFloat = 20
    static let sectionGap: CGFloat = 30
    static let rowHeight: CGFloat = 52
    static let cardRadius: CGFloat = 18
    /// Inset groups of rows (More, settings pages, Browse's source lists). Tighter than `cardRadius`.
    static let groupRadius: CGFloat = 16
    static let buttonRadius: CGFloat = 14
    /// In-content search fields.
    static let fieldRadius: CGFloat = 12
    static let coverRadius: CGFloat = 10
    /// Small covers in rows, 44 to 48 wide: the Continue card, Updates, History, chapter cards and search hits.
    static let thumbRadius: CGFloat = 6
    /// Monochrome icon tile at the start of a settings row. The same 32 as a Browse source tile, so hairlines line up.
    static let tileSize: CGFloat = 32
    static let tileRadius: CGFloat = 8
    /// Rows in a grouped source card: one line of name over one line of detail.
    static let sourceRowHeight: CGFloat = 60
    /// Category pills on Library.
    static let pillHeight: CGFloat = 32
    /// The Library cover grid: 3 columns on iPhone, 14pt between columns and 24pt between rows.
    static let gridColumnGap: CGFloat = 14
    static let gridRowGap: CGFloat = 24
    /// Covers in the Library grid are 108 by 160 on a 393pt screen; the ratio keeps that shape on other widths.
    static let gridCoverRatio: CGFloat = 108 / 160
    static let hairline: CGFloat = 0.5

    /// One value in both appearances, for chrome that is always dark.
    private static func fixed(_ hex: UInt32, alpha: Double = 1) -> Color {
        Color(
            red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255
        ).opacity(alpha)
    }

    private static func adaptive(dark: UInt32, light: UInt32, alpha: CGFloat = 1) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha
            )
        })
    }

    /// Liquid Glass is on from iOS 26 unless the app opts out with `UIDesignRequiresCompatibility`.
    /// Call sites still need `#available(iOS 26, *)` to reach the glass APIs.
    static var usesGlass: Bool {
        guard #available(iOS 26, *) else { return false }
        return Bundle.main.object(forInfoDictionaryKey: "UIDesignRequiresCompatibility") as? Bool != true
    }
}

extension View {
    /// The one accent-filled control a screen may have.
    func accentButton() -> some View {
        buttonStyle(.borderedProminent)
            .foregroundStyle(Theme.onAccent)
            .buttonBorderShape(.roundedRectangle(radius: Theme.buttonRadius))
    }
}

/// The initial of a source that has no icon, on a raised tile. 32pt and r8 by default, the Browse source row size.
struct SourceInitialTile: View {
    let name: String
    var size: CGFloat = 32

    private var letter: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.first ?? "?").uppercased()
    }

    var body: some View {
        Text(letter)
            .font(.system(size: size * 14 / 32, weight: .semibold))
            .foregroundStyle(Theme.label)
            .frame(width: size, height: size)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: size / 4, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A v4 group label above an inset group: small, sentence case, in the secondary colour.
struct GroupHeader: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(Theme.groupHeader)
            .foregroundStyle(Theme.secondary)
    }
}

/// A list section header in sentence case. `textCase(nil)` lifts the uppercase the list style would apply.
struct ListHeader: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.footnote)
            .textCase(nil)
    }
}
