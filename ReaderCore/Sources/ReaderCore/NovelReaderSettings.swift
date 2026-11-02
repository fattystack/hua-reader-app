import Foundation

/// Page and text colours of the novel reader. The hex pairs are the design's five themes.
public enum NovelTheme: String, Codable, CaseIterable, Sendable, Identifiable {
    case white, paper, quiet, night, black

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
        }
    }

    /// Text colour, "#RRGGBB".
    public var foreground: String {
        switch self {
        case .white: "#1C1C1E"
        case .paper: "#3B2F22"
        case .quiet: "#E5E5EA"
        case .night: "#D1D1D6"
        case .black: "#A1A1A6"
        }
    }

    /// Dark themes get light chrome and the dark colour scheme for form controls inside the book.
    public var isDark: Bool {
        switch self {
        case .white, .paper: false
        case .quiet, .night, .black: true
        }
    }

    /// Link colour: the accent on light pages, a lighter one on dark pages.
    public var link: String { isDark ? "#FF9A6B" : "#CC4A0C" }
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

    public var theme: NovelTheme
    public var font: NovelFont
    /// Body text size in points.
    public var size: Int
    public var spacing: NovelSpacing
    /// Pages turned one at a time, side by side, instead of one long scroll. The default, as in the manga reader.
    public var paged: Bool

    public init(theme: NovelTheme = .white, font: NovelFont = .serif, size: Int = NovelReaderSettings.defaultSize,
                spacing: NovelSpacing = .normal, paged: Bool = true) {
        self.theme = theme
        self.font = font
        self.size = min(max(size, Self.sizeRange.lowerBound), Self.sizeRange.upperBound)
        self.spacing = spacing
        self.paged = paged
    }

    public static let standard = NovelReaderSettings()

    public func clamped() -> NovelReaderSettings {
        NovelReaderSettings(theme: theme, font: font, size: size, spacing: spacing, paged: paged)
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
    public func css() -> String {
        let margin = spacing.margin
        var rules = """
        :root { color-scheme: \(theme.isDark ? "dark" : "light"); --novel-vw: 100vw; --novel-vh: 100vh; }
        html { background: \(theme.background) !important; -webkit-text-size-adjust: none !important; }
        body { background: \(theme.background) !important; color: \(theme.foreground) !important; font-family: \(font.cssFamily) !important; font-size: \(size)px !important; line-height: \(spacing.lineHeight) !important; margin: 0 !important; box-sizing: border-box !important; -webkit-tap-highlight-color: transparent; }
        body, body * { color: \(theme.foreground) !important; background-color: transparent !important; font-family: inherit !important; }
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
        .novel-turn .card { display: block; font: inherit; color: \(theme.foreground) !important; background: transparent !important; border: 1.5px solid \(theme.foreground); border-radius: 14px; padding: 14px 20px; -webkit-appearance: none; appearance: none; }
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
