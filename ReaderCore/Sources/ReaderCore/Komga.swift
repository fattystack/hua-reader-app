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
    public struct Metadata: Codable, Hashable, Sendable { public var title: String? }
    public var id: String
    public var name: String
    public var booksCount: Int
    public var metadata: Metadata?

    public var title: String { metadata?.title ?? name }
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

    /// Extension for the original file, which the importer uses to pick a reader; unknown types are assumed to be CBZ.
    public var fileExtension: String {
        switch media.mediaType {
        case "application/pdf": "pdf"
        case "application/x-rar-compressed", "application/vnd.rar", "application/x-cbr": "cbr"
        default: "cbz"
        }
    }

    /// "Unread", "Page 2 of 3" or "Read".
    public var statusText: String {
        guard let progress = readProgress else { return "Unread" }
        return progress.completed ? "Read" : "Page \(progress.page) of \(media.pagesCount)"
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
    public func books(series: String, page: Int) -> URL? {
        url("series/\(series)/books", ids: [series], ["page": "\(page)", "size": "100", "sort": "metadata.numberSort,asc"])
    }
    public func searchSeries(_ term: String) -> URL? { url("series", ["search": term, "page": "0", "size": "20"]) }
    public func latestSeries(page: Int) -> URL? { url("series/latest", ["page": "\(page)", "size": "50"]) }
    public var latestBooks: URL? { url("books/latest", ["page": "0", "size": "50"]) }
    public func seriesThumbnail(_ id: String) -> URL? { url("series/\(id)/thumbnail", ids: [id]) }
    public func bookThumbnail(_ id: String) -> URL? { url("books/\(id)/thumbnail", ids: [id]) }
    public func pages(book: String) -> URL? { url("books/\(book)/pages", ids: [book]) }
    /// `number` is 1-based, as the server counts.
    public func page(book: String, number: Int) -> URL? { url("books/\(book)/pages/\(number)", ids: [book]) }
    /// The original file of a book, for downloading.
    public func file(book: String) -> URL? { url("books/\(book)/file", ids: [book]) }
    public func readProgress(book: String) -> URL? { url("books/\(book)/read-progress", ids: [book]) }

    /// PATCH body for `readProgress(book:)`; `index` is the reader's 0-based page.
    public static func progressBody(index: Int, count: Int) -> Data {
        let body = KomgaReadProgress(page: index + 1, completed: index + 1 >= count)
        return (try? JSONEncoder().encode(body)) ?? Data()
    }
}
