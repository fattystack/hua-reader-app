import Foundation

/// One plugin in an LNReader-format repository (`plugins.min.json`): a JavaScript novel source.
public struct NovelPluginItem: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var site: String
    public var lang: String
    public var version: String
    /// The plugin's code.
    public var url: String
    public var iconUrl: String

    public init(id: String, name: String, site: String, lang: String, version: String, url: String, iconUrl: String) {
        self.id = id
        self.name = name
        self.site = site
        self.lang = lang
        self.version = version
        self.url = url
        self.iconUrl = iconUrl
    }

    public var codeURL: URL? { NovelPluginRepo.webURL(url) }
    public var iconURL: URL? { NovelPluginRepo.webURL(iconUrl) }

    /// The language as the repository names it, with the bidi marks some entries carry removed.
    public var language: String {
        lang.unicodeScalars.filter { !["\u{200E}", "\u{200F}"].contains($0) }.map(String.init).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func isUpdate(over installed: String) -> Bool { NovelPluginRepo.isNewer(version, than: installed) }
}

public enum NovelPluginRepo {
    /// Largest list or plugin file the app will read. Real lists are about 120 KB and plugins under 100 KB.
    public static let maxBytes = 5 * 1024 * 1024

    /// The plugins a repository lists. Entries without a usable id, name or http(s) code link are skipped;
    /// a list with none left is not a repository. Later entries with the same id replace earlier ones.
    public static func parse(_ data: Data) throws -> [NovelPluginItem] {
        guard data.count <= maxBytes,
              let array = try? JSONSerialization.jsonObject(with: data) as? [Any] else { throw ExternalRepoError.notARepo }
        var byID: [String: Int] = [:]
        var items: [NovelPluginItem] = []
        for case let entry as [String: Any] in array {
            func text(_ key: String) -> String {
                switch entry[key] {
                case let value as String: value.trimmingCharacters(in: .whitespacesAndNewlines)
                case let value as NSNumber: value.stringValue
                default: ""
                }
            }
            let item = NovelPluginItem(
                id: text("id"), name: text("name"), site: text("site"), lang: text("lang"),
                version: text("version"), url: text("url"), iconUrl: text("iconUrl")
            )
            guard isValidID(item.id), !item.name.isEmpty, item.codeURL != nil else { continue }
            if let index = byID[item.id] {
                items[index] = item
            } else {
                byID[item.id] = items.count
                items.append(item)
            }
        }
        guard !items.isEmpty else { throw ExternalRepoError.notARepo }
        return items
    }

    /// A plugin id becomes a folder name, so it may hold only letters, digits, space, dot, dash and underscore,
    /// may not start with a dot, and is at most 64 characters.
    public static func isValidID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 64, !id.hasPrefix("."), id.trimmingCharacters(in: .whitespaces) == id else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || " ._-".unicodeScalars.contains(scalar))
        }
    }

    /// An http or https link, with spaces and brackets in plugin file names escaped; nil for anything else.
    public static func webURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let url = URL(string: trimmed) ?? URL(string: trimmed.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.subtracting(CharacterSet(charactersIn: "[]"))) ?? "")
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else { return nil }
        return url
    }

    /// Dotted version comparison; missing parts count as 0 and non-numeric parts compare as text.
    public static func isNewer(_ candidate: String, than installed: String) -> Bool {
        let a = candidate.split(separator: ".").map(String.init)
        let b = installed.split(separator: ".").map(String.init)
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : "0"
            let right = index < b.count ? b[index] : "0"
            if let l = Int(left), let r = Int(right) {
                if l != r { return l > r }
            } else if left != right {
                return left.compare(right, options: .numeric) == .orderedDescending
            }
        }
        return false
    }

    /// "LNReader plugins" for the official repository, else the host it is served from.
    public static func name(for url: URL) -> String {
        let text = url.absoluteString.lowercased()
        if text.contains("lnreader-plugins") || text.contains("lnreader/") { return "LNReader plugins" }
        return url.host ?? "Novel plugins"
    }

    /// Languages in the list, sorted, without the bidi marks some entries carry.
    public static func languages(_ items: [NovelPluginItem]) -> [String] {
        Array(Set(items.map(\.language).filter { !$0.isEmpty })).sorted()
    }
}

/// What the plugin runtime says about a loaded plugin.
public struct NovelPluginDescriptor: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var site: String
    public var version: String
    public var hasParsePage: Bool
    /// Headers covers need (a Referer, a cookie), as the plugin's `imageRequestInit` gives them.
    public var imageHeaders: [String: String]

    public init(id: String, name: String, site: String, version: String, hasParsePage: Bool, imageHeaders: [String: String]) {
        self.id = id
        self.name = name
        self.site = site
        self.version = version
        self.hasParsePage = hasParsePage
        self.imageHeaders = imageHeaders
    }
}

/// A novel in a plugin's list: its title, its path on the site (the plugin's own key), and a cover link.
public struct NovelPluginNovel: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var name: String
    public var path: String
    public var cover: String?

    public init(name: String, path: String, cover: String? = nil) {
        self.name = name
        self.path = path
        self.cover = cover
    }

    public var id: String { path }
}

public struct NovelPluginChapter: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var name: String
    public var path: String
    public var chapterNumber: Double?
    public var releaseTime: String?
    /// Which page of the chapter list this came from, for sources that split it.
    public var page: String?

    public init(name: String, path: String, chapterNumber: Double? = nil, releaseTime: String? = nil, page: String? = nil) {
        self.name = name
        self.path = path
        self.chapterNumber = chapterNumber
        self.releaseTime = releaseTime
        self.page = page
    }

    public var id: String { path }
}

extension NovelPluginChapter {
    /// Where reading resumes in `chapters`: the chapter titled `title` first, since lists shift as chapters are added,
    /// then the 1-based `position`. Nil when neither is in the list. Resuming in Reader and exporting for LNReader
    /// both find the chapter this way.
    public static func resumeIndex(in chapters: [NovelPluginChapter], title: String?, position: Int) -> Int? {
        let index = title.flatMap { title in chapters.firstIndex { $0.name == title } } ?? (position - 1)
        return chapters.indices.contains(index) ? index : nil
    }
}

/// A novel's page: details plus the first (or only) page of its chapters.
public struct NovelPluginDetail: Codable, Equatable, Sendable {
    public var name: String
    public var path: String
    public var cover: String?
    public var author: String?
    public var artist: String?
    public var summary: String?
    /// Comma-separated, as plugins give it.
    public var genres: String?
    public var status: String?
    /// More than 1 when the chapter list continues on further pages (`parsePage`).
    public var totalPages: Double?
    public var chapters: [NovelPluginChapter]

    public init(
        name: String, path: String, cover: String? = nil, author: String? = nil, artist: String? = nil, summary: String? = nil,
        genres: String? = nil, status: String? = nil, totalPages: Double? = nil, chapters: [NovelPluginChapter]
    ) {
        self.name = name
        self.path = path
        self.cover = cover
        self.author = author
        self.artist = artist
        self.summary = summary
        self.genres = genres
        self.status = status
        self.totalPages = totalPages
        self.chapters = chapters
    }

    /// Pages of chapters the source has, at least 1. Capped so a broken count cannot start thousands of requests.
    public var chapterPages: Int { min(max(Int(totalPages ?? 1), 1), NovelPluginDetail.maxChapterPages) }
    public static let maxChapterPages = 200

    public var genreList: [String] {
        (genres ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The status in the app's wording ("On hiatus"), nil when the source says nothing useful.
    public var statusText: String? {
        guard let status, !status.isEmpty, status != "Unknown", status != "STUB" else { return nil }
        let lowered = status.lowercased()
        return lowered.prefix(1).uppercased() + lowered.dropFirst()
    }
}

public struct NovelPluginPage: Codable, Equatable, Sendable {
    public var chapters: [NovelPluginChapter]
    public init(chapters: [NovelPluginChapter]) { self.chapters = chapters }
}

public enum NovelPluginError: LocalizedError, Equatable, Sendable {
    /// The plugin's own message, as it threw it.
    case source(String)
    case notInstalled
    case timedOut
    case badReply

    public var errorDescription: String? {
        switch self {
        case .source(let message): message.isEmpty ? "The source couldn’t load this." : message
        case .notInstalled: "This source isn’t installed."
        case .timedOut: "The source took too long to answer."
        case .badReply: "The source answered with something Reader couldn’t read."
        }
    }
}

/// The runtime answers every call with JSON `{"ok": value}` or `{"error": message}`.
public enum NovelPluginReply {
    private struct Ok<T: Decodable>: Decodable { var ok: T }
    private struct Failure: Decodable { var error: String }

    public static func decode<T: Decodable>(_ type: T.Type, from json: String) throws -> T {
        let data = Data(json.utf8)
        if let failure = try? JSONDecoder().decode(Failure.self, from: data) { throw NovelPluginError.source(failure.error) }
        guard let ok = try? JSONDecoder().decode(Ok<T>.self, from: data) else { throw NovelPluginError.badReply }
        return ok.ok
    }
}

/// A chapter's HTML, as a plugin returns it, made into a page the novel reader can show.
public enum NovelPluginChapterPage {
    /// Plugins return a fragment (sometimes a whole document). The reader's stylesheet and script do the rest.
    public static func html(title: String, body: String) -> String {
        let escaped = title
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let content: String
        if let start = body.range(of: "<body", options: .caseInsensitive),
           let open = body[start.upperBound...].firstIndex(of: ">") {
            let rest = body[body.index(after: open)...]
            let end = rest.range(of: "</body>", options: [.caseInsensitive, .backwards])?.lowerBound ?? rest.endIndex
            content = String(rest[..<end])
        } else {
            content = body
        }
        return "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>\(escaped)</title></head><body>\(removingSiteNotices(content))</body></html>"
    }

    /// Sites put their own notices inside the chapter text, e.g. "If you find any errors ( Ads popup, ads redirect,
    /// broken links, non-standard content, etc.. ), Please let us know <report chapter> so we can fix it as soon as
    /// possible." They are not part of the story, so they go, together with the paragraph that held nothing else.
    static func removingSiteNotices(_ html: String) -> String {
        let marker = "\u{FFFC}"
        var text = html
        for notice in notices {
            text = notice.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: marker)
        }
        guard text.contains(marker) else { return html }
        // Drop the elements left holding only the marker, innermost first.
        while true {
            let unwrapped = emptyWrapper.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: marker)
            if unwrapped == text { break }
            text = unwrapped
        }
        return text.replacingOccurrences(of: marker, with: "")
    }

    /// The notice runs from its first words through "let us know" to "as soon as possible". Between them it crosses no
    /// tag but a link (the "<report chapter>" may be one, or escaped text), so it stays in one paragraph and never
    /// leaves an inline tag half removed.
    private static let notices: [NSRegularExpression] = [
        #"If you find any errors(?:[^<]|</?a\b[^>]*>){0,300}?let us know(?:[^<]|</?a\b[^>]*>){0,200}?as soon as possible\.?"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    private static let emptyWrapper = try! NSRegularExpression(
        pattern: #"<(p|div|span|em|i|strong|b|center|small)\b[^>]*>(?:\s|&nbsp;|<br\s*/?>)*\x{FFFC}(?:\s|&nbsp;|<br\s*/?>)*</\1\s*>"#,
        options: [.caseInsensitive]
    )
}
