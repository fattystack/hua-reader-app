import Foundation

/// A page colour and a text colour, as LNReader keeps a reader theme. Both are "#RRGGBB", upper case, so two pairs
/// compare equal when they look the same. Anything else falls back to the White theme's colour.
public struct NovelColors: Codable, Hashable, Sendable {
    public let background: String
    public let text: String

    enum CodingKeys: String, CodingKey {
        case background, text
    }

    public init(background: String, text: String) {
        self.background = Self.normalized(background) ?? "#FFFFFF"
        self.text = Self.normalized(text) ?? "#1C1C1E"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(background: try container.decode(String.self, forKey: .background),
                  text: try container.decode(String.self, forKey: .text))
    }

    /// "#RRGGBB" from "#RGB", "RGB", "#RRGGBB" or "RRGGBB"; nil for anything else, so nothing but a colour reaches the CSS.
    public static func normalized(_ hex: String) -> String? {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 3 || digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        return "#" + digits.uppercased()
    }

    /// Relative luminance of the page (WCAG), 0 for black to 1 for white.
    public var luminance: Double {
        let value = UInt32(background.dropFirst(), radix: 16) ?? 0
        let channel = { (shift: UInt32) -> Double in
            let c = Double((value >> shift) & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    /// Dark pages get light chrome and the dark colour scheme for form controls inside the book. The cut is where
    /// black and white text would have the same contrast on the page.
    public var isDark: Bool { luminance < 0.179 }

    /// Link colour: the accent on light pages, a lighter one on dark pages.
    public var link: String { isDark ? "#FF9A6B" : "#CC4A0C" }
}

/// The preset page and text colours of the novel reader. The first five are the design's own; the next five are
/// LNReader's reader presets (`presetReaderThemes`), so a reader coming from there finds the colours they used.
public enum NovelTheme: String, Codable, CaseIterable, Sendable, Identifiable {
    case white, paper, quiet, night, black
    case mist, sepia, mint, dusk, ink

    public var id: String { rawValue }

    public var label: String { rawValue.capitalized }

    /// Page colour, "#RRGGBB".
    public var background: String {
        switch self {
        case .white: "#FFFFFF"
        case .paper: "#F3EAD8"
        case .quiet: "#4A4A4F"
        case .night: "#121212"
        case .black: "#000000"
        case .mist: "#F5F5FA"
        case .sepia: "#F7DFC6"
        case .mint: "#DCE5E2"
        case .dusk: "#292832"
        case .ink: "#000000"
        }
    }

    /// Text colour, "#RRGGBB". Ink is LNReader's white at 70% on black, written solid.
    public var foreground: String {
        switch self {
        case .white: "#1C1C1E"
        case .paper: "#3B2F22"
        case .quiet: "#E5E5EA"
        case .night: "#D1D1D6"
        case .black: "#A1A1A6"
        case .mist: "#111111"
        case .sepia: "#593100"
        case .mint: "#000000"
        case .dusk: "#CCCCCC"
        case .ink: "#B3B3B3"
        }
    }

    public var colors: NovelColors { NovelColors(background: background, text: foreground) }

    public var isDark: Bool { colors.isDark }

    public var link: String { colors.link }
}

/// Typefaces the reader offers. All ship with iOS, so nothing is downloaded.
public enum NovelFont: String, Codable, CaseIterable, Sendable, Identifiable {
    case serif, sans, charter

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .serif: "New York"
        case .sans: "SF Pro"
        case .charter: "Charter"
        }
    }

    /// The CSS `font-family` stack.
    public var cssFamily: String {
        switch self {
        case .serif: "ui-serif, \"New York\", Georgia, serif"
        case .sans: "-apple-system, ui-sans-serif, \"SF Pro Text\", \"Helvetica Neue\", sans-serif"
        case .charter: "Charter, \"Iowan Old Style\", Georgia, serif"
        }
    }
}

/// Line height and side margins together, as the design's three steps.
public enum NovelSpacing: String, Codable, CaseIterable, Sendable, Identifiable {
    case tight, normal, loose

    public var id: String { rawValue }

    public var label: String { rawValue.capitalized }

    public var lineHeight: Double {
        switch self {
        case .tight: 1.4
        case .normal: 1.65
        case .loose: 1.9
        }
    }

    /// Side margin in points.
    public var margin: Int {
        switch self {
        case .tight: 20
        case .normal: 28
        case .loose: 36
        }
    }
}

/// The Text & theme sheet. One set of values applies to every novel.
public struct NovelReaderSettings: Codable, Equatable, Sendable {
    public static let key = "novelReaderSettings"
    public static let sizeRange = 14...28
    public static let defaultSize = 18
    /// How many custom themes are kept; saving one more drops the oldest.
    public static let savedThemeLimit = 10

    /// The preset last picked. `custom`, when set, is shown instead.
    public var theme: NovelTheme
    /// Colours picked by hand (Customize), as LNReader's background and text colour settings. Nil shows `theme`.
    public var custom: NovelColors?
    /// Custom colour pairs saved as themes, newest first, as LNReader's custom themes.
    public var savedThemes: [NovelColors]
    public var font: NovelFont
    /// Body text size in points.
    public var size: Int
    public var spacing: NovelSpacing
    /// Pages turned one at a time, side by side, instead of one long scroll. The default, as in the manga reader.
    public var paged: Bool

    enum CodingKeys: String, CodingKey {
        case theme, custom, savedThemes, font, size, spacing, paged
    }

    public init(theme: NovelTheme = .white, font: NovelFont = .serif, size: Int = NovelReaderSettings.defaultSize,
                spacing: NovelSpacing = .normal, paged: Bool = true, custom: NovelColors? = nil, savedThemes: [NovelColors] = []) {
        self.theme = theme
        self.custom = custom
        var unique: [NovelColors] = []
        for colors in savedThemes where !unique.contains(colors) { unique.append(colors) }
        self.savedThemes = Array(unique.prefix(Self.savedThemeLimit))
        self.font = font
        self.size = min(max(size, Self.sizeRange.lowerBound), Self.sizeRange.upperBound)
        self.spacing = spacing
        self.paged = paged
    }

    /// Settings saved before custom colours, or with a value this version doesn't know, keep everything else.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let standard = NovelReaderSettings()
        self.init(
            theme: (try? container.decodeIfPresent(NovelTheme.self, forKey: .theme)) ?? standard.theme,
            font: (try? container.decodeIfPresent(NovelFont.self, forKey: .font)) ?? standard.font,
            size: (try? container.decodeIfPresent(Int.self, forKey: .size)) ?? standard.size,
            spacing: (try? container.decodeIfPresent(NovelSpacing.self, forKey: .spacing)) ?? standard.spacing,
            paged: (try? container.decodeIfPresent(Bool.self, forKey: .paged)) ?? standard.paged,
            custom: try? container.decodeIfPresent(NovelColors.self, forKey: .custom),
            savedThemes: (try? container.decodeIfPresent([NovelColors].self, forKey: .savedThemes)) ?? []
        )
    }

    public static let standard = NovelReaderSettings()

    public func clamped() -> NovelReaderSettings {
        NovelReaderSettings(theme: theme, font: font, size: size, spacing: spacing, paged: paged, custom: custom, savedThemes: savedThemes)
    }

    // MARK: Colours

    /// The page and text colours on show.
    public var colors: NovelColors { custom ?? theme.colors }

    /// Shows a pair of colours: a preset's own pair picks that preset, anything else is custom.
    public mutating func choose(_ colors: NovelColors) {
        if let preset = NovelTheme.allCases.first(where: { $0.colors == colors }) {
            choose(preset)
        } else {
            custom = colors
        }
    }

    public mutating func choose(_ preset: NovelTheme) {
        theme = preset
        custom = nil
    }

    /// Changes the page colour and keeps the text colour, as LNReader's Background color does.
    public mutating func setBackground(_ hex: String) {
        guard let hex = NovelColors.normalized(hex) else { return }
        choose(NovelColors(background: hex, text: colors.text))
    }

    /// Changes the text colour and keeps the page colour.
    public mutating func setText(_ hex: String) {
        guard let hex = NovelColors.normalized(hex) else { return }
        choose(NovelColors(background: colors.background, text: hex))
    }

    /// The colours on show are a saved custom theme.
    public var isSavedTheme: Bool { savedThemes.contains(colors) }

    /// The colours on show are custom and not saved yet: LNReader offers Save custom theme only then.
    public var canSaveTheme: Bool { custom != nil && !isSavedTheme }

    /// Saves the colours on show as a theme, first in the list.
    public mutating func saveTheme() {
        guard canSaveTheme else { return }
        let shown = colors
        savedThemes.insert(shown, at: 0)
        if savedThemes.count > Self.savedThemeLimit { savedThemes.removeLast(savedThemes.count - Self.savedThemeLimit) }
    }

    /// Deletes the saved theme on show. Its colours stay on the page until another theme is picked, as in LNReader.
    public mutating func deleteTheme() {
        let shown = colors
        savedThemes.removeAll { $0 == shown }
    }

    /// Every theme that can be picked: the presets, the saved themes, and the colours on show when they are neither.
    public var themeChoices: [NovelColors] {
        var choices = NovelTheme.allCases.map(\.colors) + savedThemes
        if !choices.contains(colors) { choices.append(colors) }
        return choices
    }

    /// "Night" for a preset, "Custom 2" for the second saved theme, "Custom" for unsaved colours.
    public func themeLabel(for colors: NovelColors) -> String {
        if let preset = NovelTheme.allCases.first(where: { $0.colors == colors }) { return preset.label }
        if let index = savedThemes.firstIndex(of: colors) { return "Custom \(index + 1)" }
        return "Custom"
    }

    public static func load(from defaults: UserDefaults) -> NovelReaderSettings {
        guard let data = defaults.data(forKey: key),
              let stored = try? JSONDecoder().decode(NovelReaderSettings.self, from: data) else { return .standard }
        return stored.clamped()
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(clamped()) { defaults.set(data, forKey: Self.key) }
    }

    /// The stylesheet the reader injects into every chapter. Colours and type win over the book's own styles;
    /// relative sizes inside the book (headings, small print) still scale from the body size.
    /// Paged layout turns the document into columns one viewport wide; `--novel-vw` and `--novel-vh` are set by the page script.
    /// `touch-action: manipulation` keeps WebKit from holding each tap back to see whether a double-tap follows.
    public func css() -> String {
        let margin = spacing.margin
        let theme = colors
        var rules = """
        :root { color-scheme: \(theme.isDark ? "dark" : "light"); --novel-vw: 100vw; --novel-vh: 100vh; }
        html { background: \(theme.background) !important; -webkit-text-size-adjust: none !important; touch-action: manipulation; }
        body { background: \(theme.background) !important; color: \(theme.text) !important; font-family: \(font.cssFamily) !important; font-size: \(size)px !important; line-height: \(spacing.lineHeight) !important; margin: 0 !important; box-sizing: border-box !important; -webkit-tap-highlight-color: transparent; }
        body, body * { color: \(theme.text) !important; background-color: transparent !important; font-family: inherit !important; }
        p, div, span, li, td, th, blockquote, dd, dt { line-height: inherit !important; }
        a, a * { color: \(theme.link) !important; }
        img, svg, video { max-width: 100% !important; height: auto !important; }
        #novel-start { display: none !important; }
        #novel-end { margin: 3em 0 1.5em; }
        .novel-turn { font-size: \(size)px !important; }
        .novel-turn, .novel-turn * { text-align: center !important; text-indent: 0 !important; }
        .novel-turn > * { width: 100%; max-width: 22em; margin-left: auto; margin-right: auto; box-sizing: border-box; }
        .novel-turn .kicker, .novel-turn .title, .novel-turn .hint { display: block; }
        .novel-turn .kicker { font-size: 0.75em; font-weight: 500; opacity: 0.6; }
        .novel-turn .title { font-weight: 600; margin-top: 0.3em; }
        .novel-turn .finished + .card { margin-top: 1.25em; }
        .novel-turn .card { display: block; font: inherit; color: \(theme.text) !important; background: transparent !important; border: 1.5px solid \(theme.text); border-radius: 14px; padding: 14px 20px; -webkit-appearance: none; appearance: none; }
        .novel-turn .card:active { opacity: 0.6; }
        .novel-turn .card.static { border-color: transparent; opacity: 0.6; }
        .novel-turn .hint { font-size: 0.75em; opacity: 0.45; margin-top: 1.5em; }

        """
        if paged {
            // The whole document is the multi-column box, one column per screen, so it scrolls sideways a page at a
            // time. Columns on the body instead are clipped by the body itself in WebKit, and nothing turns.
            // The root's top and bottom padding repeat on every page; the body's side padding repeats in every column.
            // The neighbouring chapters get a page each, before and after the text, with their card in the middle. A
            // card page is a little shorter than a column so rounding never spills it onto a page of its own.
            // In a two-page spread (`html.novel-spread`, set by the page script) a column is half a screen, and blank
            // pads keep the chapter cards on screens of their own.
            rules += """
            html { height: var(--novel-vh) !important; margin: 0 !important; padding: 24px 0 !important; box-sizing: border-box !important; overflow-x: auto !important; overflow-y: hidden !important; column-width: var(--novel-col, var(--novel-vw)) !important; column-gap: 0 !important; column-fill: auto !important; }
            body { height: auto !important; overflow: visible !important; padding: 0 \(margin)px !important; }
            img, svg, video { max-height: calc(var(--novel-vh) - 48px) !important; object-fit: contain; }
            #novel-start, #novel-end { display: flex !important; flex-direction: column; justify-content: center; height: calc(var(--novel-vh) - 52px); margin: 0 !important; padding: 0 !important; overflow: hidden; break-inside: avoid; -webkit-column-break-inside: avoid; }
            #novel-start { break-after: column; -webkit-column-break-after: always; }
            #novel-end { break-before: column; -webkit-column-break-before: always; }
            .novel-pad { display: none !important; }
            html.novel-spread .novel-pad:not(.off) { display: block !important; height: calc(var(--novel-vh) - 52px); margin: 0 !important; padding: 0 !important; break-before: column; -webkit-column-break-before: always; break-after: column; -webkit-column-break-after: always; }

            """
        } else {
            rules += """
            body { padding: 24px \(margin)px 64px !important; }
            .novel-turn .hint { display: none !important; }

            """
        }
        return rules
    }
}
