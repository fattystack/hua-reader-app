import CryptoKit
import Foundation

/// One page of a Komga paged response.
public struct KomgaPage<Item: Codable & Sendable>: Codable, Sendable {
    public var content: [Item]
    public var last: Bool
}

public struct KomgaLibrary: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
}

public struct KomgaSeries: Codable, Hashable, Sendable, Identifiable {
    public struct Metadata: Codable, Hashable, Sendable {
        public var title: String?
        /// "ONGOING", "ENDED", "HIATUS" or "ABANDONED".
        public var status: String?
        public var genres: [String]?
        public var tags: [String]?
        public var summary: String?
        public var alternateTitles: [AlternateTitle]?
        /// "LEFT_TO_RIGHT", "RIGHT_TO_LEFT", "VERTICAL" or "WEBTOON"; empty when the series has none set.
        public var readingDirection: String?
        /// A language code such as "en" or "ko"; empty when unset.
        public var language: String?
    }
    public struct AlternateTitle: Codable, Hashable, Sendable {
        public var label: String?
        public var title: String
    }
    public struct BooksMetadata: Codable, Hashable, Sendable {
        public struct Author: Codable, Hashable, Sendable {
            public var name: String
            public var role: String?
        }
        public var authors: [Author]?
    }
    public var id: String
    public var name: String
    public var booksCount: Int
    public var metadata: Metadata?
    public var booksMetadata: BooksMetadata?

    public var title: String { metadata?.title ?? name }

    /// "Ongoing", "Ended" and so on; nil when the server sent none.
    public var statusText: String? { metadata?.status.flatMap { $0.isEmpty ? nil : $0.capitalized } }

    /// Writers first, then everyone else, comma separated, without repeats; nil with no authors.
    public var authorText: String? {
        let authors = (booksMetadata?.authors ?? []).sorted { ($0.role == "writer") && ($1.role != "writer") }
        var seen = Set<String>()
        let names = authors.map(\.name).filter { !$0.isEmpty && seen.insert($0).inserted }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    /// The server's own alternate titles, as plain strings.
    public var alternateTitleList: [String] { (metadata?.alternateTitles ?? []).map(\.title) }

    /// Genres, else tags, for the chips under the summary.
    public var genreChips: [String] { metadata?.genres?.isEmpty == false ? metadata!.genres! : (metadata?.tags ?? []) }

    /// What the series' metadata says about how it is read: its reading direction (set on the server, or by the
    /// ComicInfo.xml Komga scanned), genres and tags, and language.
    public var readingHints: SeriesReadingHints {
        let declared: ReadingMode? = switch metadata?.readingDirection ?? "" {
        case "LEFT_TO_RIGHT": .ltr
        case "RIGHT_TO_LEFT": .rtl
        case "VERTICAL": .verticalPaged
        case "WEBTOON": .vertical
        default: nil
        }
        return SeriesReadingHints(
            declared: declared,
            genres: (metadata?.genres ?? []) + (metadata?.tags ?? []),
            language: metadata?.language.flatMap { $0.isEmpty ? nil : $0 }
        )
    }
}

extension KomgaSeries {
    /// A bare series, for reopening one from a saved record before the server answers.
    public init(id: String, name: String, booksCount: Int) {
        self.id = id
        self.name = name
        self.booksCount = booksCount
    }

    /// Other series sharing a genre or an author with this one, most shared first, then by title; at most `limit`.
    /// Komga's API has no "related series" link, so overlap is the only signal.
    public func similar(in all: [KomgaSeries], limit: Int = 12) -> [KomgaSeries] {
        func keys(_ series: KomgaSeries) -> Set<String> {
            let genres = (series.metadata?.genres ?? []).map { "g:" + $0.lowercased() }
            let authors = (series.booksMetadata?.authors ?? []).map { "a:" + $0.name.lowercased() }
            return Set(genres + authors)
        }
        let mine = keys(self)
        var scored: [(series: KomgaSeries, score: Int)] = []
        for other in all where other.id != id {
            let score = keys(other).intersection(mine).count
            if score > 0 { scored.append((other, score)) }
        }
        scored.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.series.title.localizedCaseInsensitiveCompare($1.series.title) == .orderedAscending
        }
        return scored.prefix(limit).map { $0.series }
    }
}

public struct KomgaReadProgress: Codable, Hashable, Sendable {
    /// 1-based page the server last saw.
    public var page: Int
    public var completed: Bool
}

public struct KomgaBook: Codable, Hashable, Sendable, Identifiable {
    public struct Media: Codable, Hashable, Sendable {
        public var pagesCount: Int
        public var mediaType: String?
    }
    public struct Metadata: Codable, Hashable, Sendable { public var title: String? }
    public var id: String
    public var name: String
    public var media: Media
    public var metadata: Metadata?
    public var readProgress: KomgaReadProgress?
    /// Present on Komga's book listings; used to group the latest books by series.
    public var seriesId: String?
    public var seriesTitle: String?

    public var title: String { metadata?.title ?? name }

    /// Where to open: the saved page as a 0-based index, or the start for unread and finished books.
    public var startIndex: Int {
        guard let progress = readProgress, !progress.completed else { return 0 }
        return min(max(0, progress.page - 1), max(0, media.pagesCount - 1))
    }

    /// An EPUB book (Komga serves them since 1.8). It has no page images to stream; it is downloaded and read as a novel.
    public var isEPUB: Bool { media.mediaType == "application/epub+zip" }

    /// Extension for the original file, which the importer uses to pick a reader; unknown types are assumed to be CBZ.
    public var fileExtension: String {
        switch media.mediaType {
        case "application/pdf": "pdf"
        case "application/epub+zip": PageList.epubExtension
        case "application/x-rar-compressed", "application/vnd.rar", "application/x-cbr": "cbr"
        default: "cbz"
        }
    }

    /// "Unread", "Page 2 of 3" or "Read". An EPUB in progress has no page count worth showing, so it is "Reading".
    public var statusText: String {
        guard let progress = readProgress else { return "Unread" }
        if progress.completed { return "Read" }
        return isEPUB ? "Reading" : "Page \(progress.page) of \(media.pagesCount)"
    }
}

/// Builds Komga REST URLs below a server address (which may sit under a path prefix).
public struct KomgaAPI: Hashable, Sendable {
    public var base: URL

    public init(base: URL) { self.base = base }

    /// Komga ids are alphanumeric; anything else (such as "../x") must never reach a URL or a file path.
    public static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) }
    }

    /// A folder name for a book's cache, unique per server and id; nil for an invalid id.
    public func cacheKey(book: String) -> String? {
        guard Self.isValidID(book) else { return nil }
        return SHA256.hash(data: Data("\(base.absoluteString)\n\(book)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func url(_ path: String, ids: [String] = [], _ query: [String: String] = [:]) -> URL? {
        guard ids.allSatisfy(Self.isValidID) else { return nil }
        var root = base.absoluteString
        if root.hasSuffix("/") { root.removeLast() }
        guard var components = URLComponents(string: root + "/api/v1/" + path) else { return nil }
        if !query.isEmpty {
            // URLQueryItem leaves "+" alone, which servers read as a space.
            let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#"))
            components.percentEncodedQueryItems = query.sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value.addingPercentEncoding(withAllowedCharacters: allowed)) }
        }
        return components.url
    }

    public var libraries: URL? { url("libraries") }
    public func series(library: String, page: Int) -> URL? {
        url("series", ids: [library], ["library_id": library, "page": "\(page)", "size": "50"])
    }
    /// One series with its metadata, for a Library entry that only stored the id.
    public func series(id: String) -> URL? { url("series/\(id)", ids: [id]) }
    public func books(series: String, page: Int) -> URL? {
        url("series/\(series)/books", ids: [series], ["page": "\(page)", "size": "100", "sort": "metadata.numberSort,asc"])
    }
    /// First 200 series on the server, for finding similar ones.
    public var someSeries: URL? { url("series", ["page": "0", "size": "200"]) }
    public func searchSeries(_ term: String) -> URL? { url("series", ["search": term, "page": "0", "size": "20"]) }
    public func latestSeries(page: Int) -> URL? { url("series/latest", ["page": "\(page)", "size": "50"]) }
    public var latestBooks: URL? { url("books/latest", ["page": "0", "size": "50"]) }
    public func seriesThumbnail(_ id: String) -> URL? { url("series/\(id)/thumbnail", ids: [id]) }
    /// The series page of the Komga web app, for sharing.
    public func seriesPage(_ id: String) -> URL? {
        guard Self.isValidID(id) else { return nil }
        return base.appendingPathComponent("series").appendingPathComponent(id)
    }
    /// One book with its page count and read progress, for opening a chapter the Updates list found.
    public func book(id: String) -> URL? { url("books/\(id)", ids: [id]) }
    public func bookThumbnail(_ id: String) -> URL? { url("books/\(id)/thumbnail", ids: [id]) }
    public func pages(book: String) -> URL? { url("books/\(book)/pages", ids: [book]) }
    /// `number` is 1-based, as the server counts.
    public func page(book: String, number: Int) -> URL? { url("books/\(book)/pages/\(number)", ids: [book]) }
    /// The original file of a book, for downloading.
    public func file(book: String) -> URL? { url("books/\(book)/file", ids: [book]) }
    public func readProgress(book: String) -> URL? { url("books/\(book)/read-progress", ids: [book]) }
    /// GET and PUT the Readium-style position of an EPUB book (Komga 1.9 and later).
    public func progression(book: String) -> URL? { url("books/\(book)/progression", ids: [book]) }

    /// PATCH body for `readProgress(book:)`; `index` is the reader's 0-based page.
    public static func progressBody(index: Int, count: Int) -> Data {
        let body = KomgaReadProgress(page: index + 1, completed: index + 1 >= count)
        return (try? JSONEncoder().encode(body)) ?? Data()
    }

    /// PUT body for `progression(book:)`: a Readium locator for `location` in a novel of `chapters`.
    /// `href` is the chapter document's path inside the EPUB, as Komga's manifest names it.
    public static func progressionBody(
        href: String, title: String?, location: NovelLocation, chapterCount: Int, device: String, modified: Date = .now
    ) -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var locator: [String: Any] = [
            "href": href,
            "type": "application/xhtml+xml",
            "locations": [
                "progression": location.progression,
                "totalProgression": location.total(chapterCount: chapterCount),
            ],
        ]
        if let title, !title.isEmpty { locator["title"] = title }
        let body: [String: Any] = [
            "modified": formatter.string(from: modified),
            "device": ["id": device, "name": "Reader"],
            "locator": locator,
        ]
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
    }

    /// The chapter and progression a Komga progression answer points at, matched to `chapters` by path. Nil when unknown.
    public static func location(from data: Data, chapters: [NovelChapter]) -> NovelLocation? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let locator = object["locator"] as? [String: Any], let href = locator["href"] as? String else { return nil }
        let path = EPUB.normalize(href.removingPercentEncoding ?? href)
        guard let index = chapters.firstIndex(where: { $0.path == path || $0.path.hasSuffix("/" + path) }) else { return nil }
        let locations = locator["locations"] as? [String: Any]
        let progression = (locations?["progression"] as? Double) ?? 0
        return NovelLocation(chapter: index, progression: progression)
    }
}
