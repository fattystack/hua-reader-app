import Foundation

/// What a series says about itself that tells how it is read: a direction it states outright, its genres and tags,
/// and its language. Empty hints leave the choice to the page shapes.
public struct SeriesReadingHints: Equatable, Sendable {
    /// A direction the series states itself: Komga's reading direction, or ComicInfo.xml's `Manga` field.
    public var declared: ReadingMode?
    /// Genres and tags, as the source wrote them.
    public var genres: [String]
    /// The language of the series or of its source, as a code such as "ko", "ja" or "zh-Hans".
    public var language: String?

    public init(declared: ReadingMode? = nil, genres: [String] = [], language: String? = nil) {
        self.declared = declared
        self.genres = genres
        self.language = language
    }

    public static let none = SeriesReadingHints()

    public var isEmpty: Bool { declared == nil && genres.isEmpty && (language ?? "").isEmpty }

    /// Genres from one comma-separated string, the way extension sources and ComicInfo.xml write them.
    public static func genres(from list: String) -> [String] {
        list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

/// The kind of book a series is, as far as its reading direction goes.
public enum SeriesStyle: String, Equatable, Sendable {
    /// Korean and Chinese strips: read top to bottom.
    case webtoon
    /// Japanese manga: right to left.
    case manga
    /// Western comics: left to right.
    case comic

    public var mode: ReadingMode {
        switch self {
        case .webtoon: .vertical
        case .manga: .rtl
        case .comic: .ltr
        }
    }

    // Genres and the words below are compared folded: lower case, no accents, letters and digits only, so
    // "Long Strip", "long-strip" and "LongStrip" are one word, and "Shōnen" is "shonen". The lists are folded the same
    // way, as folding can decompose Hangul.

    /// Words that mark a strip wherever they appear in a genre: "Korean Webtoon" and "Manhwa (Korean)" count too.
    private static let webtoonWords = ["webtoon", "longstrip", "manhwa", "manhua", "웹툰", "韩漫", "韓漫", "条漫", "條漫"].map(SeriesStyle.fold)
    /// Whole genres that mark manga. Japanese demographics only: "Isekai" or "Action" say nothing about the direction.
    private static let mangaGenres = Set([
        "manga", "shounen", "shonen", "shounenai", "shonenai", "seinen", "shoujo", "shojo", "shoujoai", "shojoai",
        "josei", "kodomo", "yonkoma", "4koma", "doujinshi", "日漫",
    ].map(SeriesStyle.fold))
    /// Whole genres that mark a western comic. Not "Western", which is a genre of cowboys, nor "Web Comic", which on
    /// MangaDex covers paged manga first published online.
    private static let comicGenres = Set([
        "comic", "comics", "americancomic", "americancomics", "westerncomic", "westerncomics", "superhero",
        "superheroes", "bandedessinee", "francobelgian", "eurocomic", "eurocomics",
    ].map(SeriesStyle.fold))

    /// The style the genres name, and the genre that named it; nil when none does. A strip wins over manga and manga
    /// over comic: a manhwa tagged Shounen is still a strip, and plenty of sources tag every manga "Comic".
    public static func from(genres: [String]) -> (style: SeriesStyle, genre: String)? {
        let folded = genres.map { (original: $0, key: fold($0)) }.filter { !$0.key.isEmpty }
        if let hit = folded.first(where: { entry in webtoonWords.contains { entry.key.contains($0) } }) {
            return (.webtoon, hit.original)
        }
        if let hit = folded.first(where: { mangaGenres.contains($0.key) }) { return (.manga, hit.original) }
        if let hit = folded.first(where: { comicGenres.contains($0.key) }) { return (.comic, hit.original) }
        return nil
    }

    /// The style a language suggests: Korean sites are strips, Japanese ones manga. Chinese sites carry translated manga
    /// as often as manhua, and other languages carry everything, so they say nothing.
    public static func from(language: String?) -> SeriesStyle? {
        switch ExtensionLanguage.of([language ?? ""]) {
        case .korean: .webtoon
        case .japanese: .manga
        default: nil
        }
    }

    static func fold(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }
}

/// The automatic reading mode, and what it was picked from.
public struct DetectedReadingMode: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// The series states its direction itself.
        case declared
        /// Most pages are tall strips.
        case tallPages
        /// One of the series' genres or tags.
        case genre(String)
        /// The language of the series or its source.
        case language(String)
        /// Nothing said otherwise: the default of the place it was opened from.
        case fallback
    }

    public var mode: ReadingMode
    public var reason: Reason

    public init(mode: ReadingMode, reason: Reason) {
        self.mode = mode
        self.reason = reason
    }

    /// One line for the reader's Reading sheet, under the mode tiles, saying why the reader opened in this mode.
    /// Nil for the plain default, which needs no explaining.
    public var explanation: String? {
        let why: String
        switch reason {
        case .declared: why = "the series is set to read this way"
        case .tallPages: why = "the pages are long strips"
        case .genre(let genre): why = "the series is tagged \(genre)"
        case .language(let code): why = "the series is in \(Self.languageName(code))"
        case .fallback: return nil
        }
        return "Picked automatically: \(why)."
    }

    private static func languageName(_ code: String) -> String {
        switch SeriesStyle.from(language: code) {
        case .webtoon: "Korean"
        case .manga: "Japanese"
        default: code
        }
    }
}

extension ReadingMode {
    /// The mode a series opens in when nobody picked one: a vertical mode the series states, else a webtoon when most
    /// pages are tall strips, else a paged direction the series states, else the style its genres or language name,
    /// else `fallback`.
    ///
    /// Tall pages come before a stated paged direction because Komga turns ComicInfo's `<Manga>No</Manga>` into
    /// left to right, which says nothing about a strip; they come before genres because a strip reads best as one
    /// whatever it is tagged. Genres come before the remaining page shapes because many webtoon sources cut their
    /// strips into page-sized pieces. Language is weakest: Korean sites carry translated manga too, so it names a
    /// webtoon only until three pages are in and none of them is a strip.
    public static func detected(
        hints: SeriesReadingHints, pages: [PixelSize], fallback: ReadingMode
    ) -> DetectedReadingMode {
        if let declared = hints.declared, declared.isVertical { return DetectedReadingMode(mode: declared, reason: .declared) }
        let tall = !pages.isEmpty && suggested(for: pages) == .vertical
        if tall { return DetectedReadingMode(mode: .vertical, reason: .tallPages) }
        if let declared = hints.declared { return DetectedReadingMode(mode: declared, reason: .declared) }
        if let named = SeriesStyle.from(genres: hints.genres) {
            return DetectedReadingMode(mode: named.style.mode, reason: .genre(named.genre))
        }
        if let style = SeriesStyle.from(language: hints.language), let language = hints.language,
           style != .webtoon || pages.count < 3 {
            return DetectedReadingMode(mode: style.mode, reason: .language(language))
        }
        return DetectedReadingMode(mode: fallback, reason: .fallback)
    }
}
