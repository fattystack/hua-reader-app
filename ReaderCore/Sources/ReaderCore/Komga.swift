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
    public struct Media: Codable, Hashable, Sendable { public var pagesCount: Int }
    public struct Metadata: Codable, Hashable, Sendable { public var title: String? }
    public var id: String
    public var name: String
    public var media: Media
    public var metadata: Metadata?
    public var readProgress: KomgaReadProgress?

    public var title: String { metadata?.title ?? name }

    /// Where to open: the saved page as a 0-based index, or the start for unread and finished books.
    public var startIndex: Int {
        guard let progress = readProgress, !progress.completed else { return 0 }
        return min(max(0, progress.page - 1), max(0, media.pagesCount - 1))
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

    private func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var root = base.absoluteString
        if root.hasSuffix("/") { root.removeLast() }
        var components = URLComponents(string: root + "/api/v1/" + path)!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return components.url!
    }

    public var libraries: URL { url("libraries") }
    public func series(library: String, page: Int) -> URL {
        url("series", ["library_id": library, "page": "\(page)", "size": "50"])
    }
    public func books(series: String, page: Int) -> URL {
        url("series/\(series)/books", ["page": "\(page)", "size": "100", "sort": "metadata.numberSort,asc"])
    }
    public func seriesThumbnail(_ id: String) -> URL { url("series/\(id)/thumbnail") }
    public func bookThumbnail(_ id: String) -> URL { url("books/\(id)/thumbnail") }
    public func pages(book: String) -> URL { url("books/\(book)/pages") }
    /// `number` is 1-based, as the server counts.
    public func page(book: String, number: Int) -> URL { url("books/\(book)/pages/\(number)") }
    public func readProgress(book: String) -> URL { url("books/\(book)/read-progress") }

    /// PATCH body for `readProgress(book:)`; `index` is the reader's 0-based page.
    public static func progressBody(index: Int, count: Int) -> Data {
        let body = KomgaReadProgress(page: index + 1, completed: index + 1 >= count)
        return (try? JSONEncoder().encode(body)) ?? Data()
    }
}
