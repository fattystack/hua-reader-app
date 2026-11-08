import SwiftUI

/// v4 tokens. Light mode follows iOS's own colours. Dark mode is a neutral grey ramp on #1C1C1E instead of iOS's pure black,
/// the same greys as the reader's sheets, and each text colour reads at 4.5:1 or better on the page and on cards.
enum Theme {
    /// The grey page in Dark. Cover accents are measured against it.
    static let darkPageHex: UInt32 = 0x1C1C1E
    /// The page behind every screen. iOS draws pure black behind lists and pages in Dark, so each page sets this itself
    /// (`themedPage()`, `themedList()`).
    static let background = charcoal(darkPageHex, light: .background)
    /// Inset grouped cards, search field, segmented track.
    static let surface = charcoal(0x2C2C2E, light: .secondaryBackground)
    /// Icon tiles, selected pills, sheet cards.
    static let raised = charcoal(0x3A3A3C, light: .gray5)
    static let separator = charcoal(0x444446, light: .opaqueSeparator)
    /// The page behind a grouped list or form. Light keeps iOS's grey page under white rows; Dark is the grey page.
    static let groupedBackground = charcoal(darkPageHex, light: .groupedBackground)
    /// A row in a grouped list or form: white in Light, the card colour in Dark.
    static let groupedRow = charcoal(0x2C2C2E, light: .secondaryGroupedBackground)
    static let label = Color(.label)
    /// Captions, read items, unselected pills. iOS's grey reads below 4.5:1 on a dark card, so Dark uses a lighter one.
    static let secondary = charcoal(0x9A9A9F, light: .gray)
    /// Authors and sub-titles in bars.
    static let tertiary = adaptive(dark: 0xB7B7BB, light: 0x636366)
    /// Long body copy such as a synopsis: lighter than a label, brighter than a caption.
    static let bodyText = adaptive(dark: 0xD2D2D6, light: 0x3A3A3C)
    static let chevron = adaptive(dark: 0x68686C, light: 0xC7C7CC)
    /// One primary action per screen, progress, unread dots. Keep it in step with the AccentColor asset.
    /// Blossom pink from the app icon: Dark is the icon's dark ring, #DA6186 (4.9:1 on the grey page, 6:1 under black).
    /// Light is the icon's light ring, #C64163, lifted a hair to #C84768 so it keeps 4.5:1 against a white page and
    /// against black `onAccent` text at once; the ring itself reads at 4.3:1 under black.
    /// A series page swaps in its cover's colour through `seriesAccent`.
    static let accent = adaptive(dark: 0xDA6186, light: 0xC84768)
    /// Text and glyphs on the accent: the page colour in Dark, black in Light.
    static let onAccent = adaptive(dark: darkPageHex, light: 0x000000)
    /// The dark-appearance accent as a fixed colour, for chrome that always sits on black: the chapter-end ring and the tap-zone hint.
    static let accentFixed = fixed(0xDA6186)
    /// Text on `accentFixed`: the new-chapters pill on a Library cover, pink whatever the appearance.
    static let onAccentFixed = fixed(0x000000)
    /// Error messages, the adult-content mark and destructive actions drawn by hand. A warmer red than the blossom pink
    /// so an error never reads as the accent: #FF6B66 in Dark (6.1:1 on the page, 5:1 on a card), #D70015 in Light
    /// (5.4:1 on white, 4.8:1 on the grouped page).
    static let destructive = adaptive(dark: 0xFF6B66, light: 0xD70015)
    /// `destructive` for the reader's sheets, which are always dark.
    static let destructiveFixed = fixed(0xFF6B66)

    static let tabBarFill = adaptive(dark: 0x343436, light: 0xFFFFFF, alpha: 0.82)
    /// The Library header's glass pill: the raised grey at 88% over a blur (UX 16).
    static let headerMenuFill = adaptive(dark: 0x3A3A3C, light: 0xFFFFFF, alpha: 0.88)
    /// The ring that lifts the badge dot off the header pill.
    static let headerBadgeRing = adaptive(dark: 0x3A3A3C, light: 0xFFFFFF)
    /// The chosen segment of an in-content segmented control (Updates): one step above raised on dark, white on light.
    static let segmentSelected = adaptive(dark: 0x48484A, light: 0xFFFFFF)
    /// The unread pill on a Library cover: rgba(0,0,0,0.72), always over artwork.
    static let coverBadgeFill = Color.black.opacity(0.72)
    static let tabBarBorder = label.opacity(0.08)
    static let tabBarItem = adaptive(dark: 0xE5E5E7, light: 0x2C2C2E)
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

    /// Cover grids (Library, a source's Popular and Latest, a novel plugin's list): three columns on iPhone inside
    /// `margin`, a flowing grid of about the same cover size on iPad. One definition so every grid lines up.
    static func coverGridColumns(_ sizeClass: UserInterfaceSizeClass?, alignment: Alignment = .center) -> [GridItem] {
        if sizeClass == .compact {
            return Array(repeating: GridItem(.flexible(), spacing: gridColumnGap, alignment: alignment), count: 3)
        }
        return [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: gridColumnGap, alignment: alignment)]
    }

    /// One value in both appearances, for chrome that is always dark.
    private static func fixed(_ hex: UInt32, alpha: Double = 1) -> Color {
        Color(
            red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255
        ).opacity(alpha)
    }

    private static func adaptive(dark: UInt32, light: UInt32, alpha: CGFloat = 1) -> Color {
        Color(UIColor { traits in
            rgb(traits.userInterfaceStyle == .dark ? dark : light, alpha: alpha)
        })
    }

    /// iOS colours that Light keeps, so Light looks as it did before the dark ramp.
    enum SystemColor: Sendable {
        case background, secondaryBackground, groupedBackground, secondaryGroupedBackground, gray5, opaqueSeparator, gray

        var color: UIColor {
            switch self {
            case .background: .systemBackground
            case .secondaryBackground: .secondarySystemBackground
            case .groupedBackground: .systemGroupedBackground
            case .secondaryGroupedBackground: .secondarySystemGroupedBackground
            case .gray5: .systemGray5
            case .opaqueSeparator: .opaqueSeparator
            case .gray: .systemGray
            }
        }
    }

    /// A dark-ramp value in Dark and iOS's own colour in Light.
    private static func charcoal(_ dark: UInt32, light: SystemColor) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? rgb(dark) : light.color.resolvedColor(with: traits)
        })
    }

    static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// Liquid Glass is on from iOS 26 unless the app opts out with `UIDesignRequiresCompatibility`.
    /// Call sites still need `#available(iOS 26, *)` to reach the glass APIs.
    static var usesGlass: Bool {
        guard #available(iOS 26, *) else { return false }
        return Bundle.main.object(forInfoDictionaryKey: "UIDesignRequiresCompatibility") as? Bool != true
    }
}

extension View {
    /// A page on the theme's background. iOS puts pure black behind a page in Dark unless the page draws its own.
    func themedPage() -> some View {
        background(Theme.background)
    }

    /// The title of a tab's root page (Library, Browse, More): large type inside the bar, on the same row as the bar's
    /// buttons, so every tab puts its title in the same place. `.large` would put it on a row of its own under the bar,
    /// and hide it altogether under content pinned to the top, such as Browse's switcher. Pushed pages stay `.inline`.
    func tabTitle(_ title: String) -> some View {
        navigationTitle(title).toolbarTitleDisplayMode(.inlineLarge)
    }

    /// A grouped List or Form on the theme's page. Its rows take their colour from `.listRowBackground`:
    /// `Theme.groupedRow`, or clear where a row draws itself.
    func themedList() -> some View {
        scrollContentBackground(.hidden).background(Theme.groupedBackground)
    }

    /// The one accent-filled control a screen may have.
    func accentButton() -> some View {
        buttonStyle(.borderedProminent)
            .foregroundStyle(Theme.onAccent)
            .buttonBorderShape(.roundedRectangle(radius: Theme.buttonRadius))
    }
}

/// A List on the theme: the grouped page behind it and every row on `Theme.groupedRow`, where iOS would draw black and
/// grey in Dark. For lists whose rows all sit on cards. A list that clears some of its rows uses `themedList()` and sets
/// `.listRowBackground(Theme.groupedRow)` on the sections that keep cards.
struct ThemedList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        List { content.listRowBackground(Theme.groupedRow) }
            .themedList()
    }
}

/// `ThemedList` for forms.
struct ThemedForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form { content.listRowBackground(Theme.groupedRow) }
            .themedList()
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
