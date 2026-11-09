import Compression
import Foundation

/// One source inside a package, as a repository's index lists it.
public struct ExternalSourceEntry: Equatable, Sendable {
    /// The source's Mihon id, when the index gives one. Most ids are also worked out from the name and language
    /// (`MihonSourceID`); a source that sets its own id is found only by this.
    public var id: Int64?
    public var name: String
    public var lang: String

    public init(id: Int64? = nil, name: String, lang: String) {
        self.id = id
        self.name = name
        self.lang = lang
    }
}

/// One entry in a repository's index: a package that provides one or more sources.
public struct ExternalSource: Equatable, Sendable, Identifiable {
    public var name: String
    public var packageName: String
    public var languages: [String]
    public var versionCode: Int
    public var versionName: String
    /// Adult-only: hidden unless Show 18+ sources is on.
    public var nsfw: Bool
    /// Rated as mixed by the index (some adult titles, e.g. MangaDex): always listed, tagged "Some 18+".
    public var mixedContent: Bool
    public var sourceCount: Int
    /// APK file name or full URL when the index gives one.
    public var apk: String
    /// Icon link from the index (absolute or relative to it); "" when it gives none.
    public var icon: String
    /// The sources the index lists for the package, with their names, languages and ids; empty when it lists none.
    public var entries: [ExternalSourceEntry]
    public var id: String { packageName }

    public init(name: String, packageName: String, languages: [String], versionCode: Int, versionName: String, nsfw: Bool, sourceCount: Int, apk: String = "", icon: String = "", mixedContent: Bool = false, entries: [ExternalSourceEntry] = []) {
        self.name = name
        self.packageName = packageName
        self.languages = languages
        self.versionCode = versionCode
        self.versionName = versionName
        self.nsfw = nsfw
        self.mixedContent = mixedContent
        self.sourceCount = sourceCount
        self.apk = apk
        self.icon = icon
        self.entries = entries
    }

    /// A package's icon, kept beside the repository index as icon/<package>.png.
    public static func iconURL(_ packageName: String, repoIndex: URL) -> URL {
        repoIndex.deletingLastPathComponent().appending(path: "icon/\(packageName).png")
    }

    /// The index's icon, else the legacy icon/<package>.png beside it. Callers still check the scheme before fetching.
    public func iconLink(repoIndex: URL) -> URL {
        (icon.isEmpty ? nil : URL(string: icon, relativeTo: repoIndex)?.absoluteURL) ?? Self.iconURL(packageName, repoIndex: repoIndex)
    }

    /// "EN", "ALL" or "MULTI" when the package spans several languages.
    public var languageLabel: String { languages.count == 1 ? languages[0].uppercased() : languages.isEmpty ? "" : "MULTI" }

    /// The short tag a repository list shows: "EN", "JP", "CHN", "KR", "SP" or "Multi"; other languages keep their code.
    public var shortLanguage: String { ExtensionLanguage.shortLabel(languages) }

    /// "18+" for adult packages, "Some 18+" for mixed ones, nil otherwise.
    public var adultTag: String? { Self.adultTag(nsfw: nsfw, mixed: mixedContent) }

    public static func adultTag(nsfw: Bool, mixed: Bool) -> String? { nsfw ? "18+" : mixed ? "Some 18+" : nil }
}

/// One language's packages on a repository page.
public struct ExtensionLanguageSection: Equatable, Sendable, Identifiable {
    /// "multi", a base language code, or "" for packages with no language.
    public var id: String
    public var title: String
    public var sources: [ExternalSource]
}

/// The few languages a repository row names by a short tag. Any other single language shows its own code.
public enum ExtensionLanguage: String, CaseIterable, Sendable {
    case english = "EN", japanese = "JP", chinese = "CHN", korean = "KR", spanish = "SP", multi = "Multi"

    /// The filter a package belongs to, if any. A package spanning several languages (or Mihon's "all") is Multi.
    public static func of(_ languages: [String]) -> ExtensionLanguage? {
        let codes = languages.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        if codes.count > 1 || codes.contains("all") || codes.contains("multi") { return .multi }
        guard let code = codes.first else { return nil }
        switch code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? code {
        case "en": return .english
        case "ja", "jp": return .japanese
        case "zh": return .chinese
        case "ko", "kr": return .korean
        case "es": return .spanish
        default: return nil
        }
    }

    /// The language section a package lists under: "multi", "en", "ja", "zh", "ko", "es", or another base code
    /// such as "ar"; "" when the index gives none.
    public static func sectionKey(_ languages: [String]) -> String {
        if let known = of(languages) { return known.code }
        let code = languages.lazy.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.first { !$0.isEmpty } ?? ""
        return code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? code
    }

    /// "multi" or the base language code.
    var code: String {
        switch self {
        case .multi: "multi"
        case .english: "en"
        case .japanese: "ja"
        case .chinese: "zh"
        case .korean: "ko"
        case .spanish: "es"
        }
    }

    /// Sections in display order: Multi, English, Japanese, Chinese, Korean, Spanish, then every other language by
    /// name, then packages with no language. Packages inside a section are sorted by name.
    public static func sections(_ sources: [ExternalSource], locale: Locale = .current) -> [ExtensionLanguageSection] {
        let first = ["multi", "en", "ja", "zh", "ko", "es"]
        let grouped = Dictionary(grouping: sources) { sectionKey($0.languages) }
        func title(_ key: String) -> String {
            switch key {
            case "multi": return "Multi"
            case "": return "Other"
            default: return locale.localizedString(forLanguageCode: key)?.capitalized(with: locale) ?? key.uppercased()
            }
        }
        let rest = grouped.keys.filter { !first.contains($0) && !$0.isEmpty }
            .sorted { title($0).localizedStandardCompare(title($1)) == .orderedAscending }
        return (first + rest + [""]).compactMap { key in
            guard let items = grouped[key], !items.isEmpty else { return nil }
            let sorted = items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return ExtensionLanguageSection(id: key, title: title(key), sources: sorted)
        }
    }

    /// "EN" for ["en"], "Multi" for ["all"] or ["en", "fr"], "FR" for ["fr"], "" for none.
    public static func shortLabel(_ languages: [String]) -> String {
        if let known = of(languages) { return known.rawValue }
        return languages.first?.uppercased() ?? ""
    }
}

public enum ExternalRepoError: LocalizedError, Equatable, Sendable {
    case notReachable, notARepo, unsupported

    public var errorDescription: String? {
        switch self {
        case .notReachable: "Couldn’t reach that link. Check the address and your connection."
        case .notARepo: "That link isn’t a repository."
        case .unsupported: "This repository uses a format that isn’t supported."
        }
    }
}

/// A fetched repository: its identity plus every source package it lists.
public struct ExternalRepo: Equatable, Sendable {
    public var url: URL
    public var name: String
    public var website: String
    public var fingerprint: String
    public var sources: [ExternalSource]

    public init(url: URL, name: String, website: String, fingerprint: String, sources: [ExternalSource]) {
        self.url = url
        self.name = name
        self.website = website
        self.fingerprint = fingerprint
        self.sources = sources
    }

    public func visible(includeNSFW: Bool) -> [ExternalSource] { includeNSFW ? sources : sources.filter { !$0.nsfw } }
    public func sourceCount(includeNSFW: Bool) -> Int { visible(includeNSFW: includeNSFW).reduce(0) { $0 + $1.sourceCount } }
    public func languages(includeNSFW: Bool) -> [String] { Array(Set(visible(includeNSFW: includeNSFW).flatMap(\.languages))).sorted() }

    /// "ab12 cd34 ef56 7890 … 1234": the first four groups of four and the last group.
    public static func shortFingerprint(_ hex: String) -> String {
        let clean = hex.filter(\.isHexDigit).lowercased()
        let groups = stride(from: 0, to: clean.count, by: 4).map { String(clean.dropFirst($0).prefix(4)) }
        guard groups.count > 5 else { return groups.joined(separator: " ") }
        return groups.prefix(4).joined(separator: " ") + " … " + groups[groups.count - 1]
    }
}

public struct BackupExternalRepo: Codable, Equatable, Sendable {
    public var url: String
    public var name: String
    public var website: String
    public var fingerprint: String
    public var addedAt: Date
    /// "lnreader" for a novel plugin repository; nil (older backups) or "" for an extension repository.
    public var kind: String?

    public init(url: String, name: String, website: String, fingerprint: String, addedAt: Date, kind: String? = nil) {
        self.url = url
        self.name = name
        self.website = website
        self.fingerprint = fingerprint
        self.addedAt = addedAt
        self.kind = kind
    }

    /// The repositories a restore may offer to add: an http or https link that isn't added yet, each once, of a kind this
    /// version knows (an extension repository or a novel plugin list). A backup file can come from anyone, so restore
    /// asks before adding any of them, as the Add repository sheet does.
    public static func offered(_ repos: [BackupExternalRepo], known: Set<String>) -> [BackupExternalRepo] {
        var seen = known
        return repos.filter { repo in
            guard let url = URL(string: repo.url), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  url.host?.isEmpty == false, [nil, "", "lnreader"].contains(repo.kind), !seen.contains(repo.url) else { return false }
            seen.insert(repo.url)
            return true
        }
    }
}

/// Parsers for the repository formats, plus `load`, which chases links through an injected fetcher.
public enum ExternalRepoParser {
    public typealias Fetch = @Sendable (URL) async throws -> Data

    public struct Manifest: Equatable, Sendable {
        public var index: URL?
        public var name: String
        public var website: String
        public var fingerprint: String
    }

    /// Accepts a repo.json link or a direct index link (gzip protobuf or the older JSON list).
    public static func load(from url: URL, fetch: Fetch) async throws -> ExternalRepo {
        let first = try await fetchData(url, fetch)
        if first.starts(with: [0x1f, 0x8b]) { return try await protobufRepo(first, at: url, manifest: nil, fetch: fetch) }
        if let manifest = try? manifest(from: first, at: url) {
            let index = manifest.index ?? url.deletingLastPathComponent().appendingPathComponent("index.min.json")
            let data = try await fetchData(index, fetch)
            if data.starts(with: [0x1f, 0x8b]) { return try await protobufRepo(data, at: index, manifest: manifest, fetch: fetch, repoURL: url) }
            return ExternalRepo(url: url, name: manifest.name, website: manifest.website, fingerprint: manifest.fingerprint, sources: try legacySources(from: data))
        }
        let sources = try legacySources(from: first)
        return ExternalRepo(url: url, name: url.host ?? "", website: "", fingerprint: "", sources: sources)
    }

    private static func fetchData(_ url: URL, _ fetch: Fetch) async throws -> Data {
        do { return try await fetch(url) } catch { throw ExternalRepoError.notReachable }
    }

    private static func protobufRepo(_ data: Data, at url: URL, manifest: Manifest?, fetch: Fetch, repoURL: URL? = nil) async throws -> ExternalRepo {
        var index = try parseIndex(data)
        if index.sources.isEmpty, let link = index.listURL.flatMap({ URL(string: $0, relativeTo: url)?.absoluteURL }) {
            index.sources = try parseExtensionList(try gunzip(try await fetchData(link, fetch)))
        }
        return ExternalRepo(
            url: repoURL ?? url, name: manifest?.name.nilIfEmpty ?? index.name.nilIfEmpty ?? url.host ?? "",
            website: manifest?.website.nilIfEmpty ?? index.website,
            fingerprint: manifest?.fingerprint.nilIfEmpty ?? index.signingKey, sources: index.sources
        )
    }

    // MARK: repo.json

    public static func manifest(from data: Data, at url: URL) throws -> Manifest {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["index_v2"] != nil || root["meta"] != nil else { throw ExternalRepoError.notARepo }
        let meta = root["meta"] as? [String: Any] ?? [:]
        return Manifest(
            index: (root["index_v2"] as? String).flatMap { URL(string: $0, relativeTo: url)?.absoluteURL },
            name: meta["name"] as? String ?? "", website: meta["website"] as? String ?? "",
            fingerprint: meta["signingKeyFingerprint"] as? String ?? ""
        )
    }

    // MARK: index.min.json

    public static func legacySources(from data: Data) throws -> [ExternalSource] {
        struct Entry: Decodable {
            struct Item: Decodable {
                var name: String?
                var lang: String?
                /// A string in the index (the number is too big for some JSON readers); a number is taken too.
                var id: Int64?

                enum CodingKeys: String, CodingKey { case name, lang, id }

                init(from decoder: Decoder) throws {
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    name = try? container.decodeIfPresent(String.self, forKey: .name)
                    lang = try? container.decodeIfPresent(String.self, forKey: .lang)
                    if let text = try? container.decodeIfPresent(String.self, forKey: .id) {
                        id = Int64(text)
                    } else {
                        id = try? container.decodeIfPresent(Int64.self, forKey: .id)
                    }
                }
            }
            var name: String
            var pkg: String
            var lang: String?
            var code: Int?
            var version: String?
            var nsfw: Int?
            var apk: String?
            var sources: [Item]?
        }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else { throw ExternalRepoError.notARepo }
        if entries.count == 1, entries[0].name.localizedCaseInsensitiveContains("outdated") { throw ExternalRepoError.unsupported }
        return entries.map { entry in
            let own = (entry.sources ?? []).compactMap(\.lang)
            let langs = Set(own.isEmpty ? [entry.lang].compactMap { $0 } : own)
            let entries = (entry.sources ?? []).compactMap { item in
                item.name.flatMap { $0.isEmpty ? nil : ExternalSourceEntry(id: item.id, name: $0, lang: item.lang ?? entry.lang ?? "") }
            }
            return ExternalSource(
                name: entry.name, packageName: entry.pkg, languages: langs.sorted(), versionCode: entry.code ?? 0,
                versionName: entry.version ?? "", nsfw: entry.nsfw == 1, sourceCount: max(entry.sources?.count ?? 0, 1), apk: entry.apk ?? "",
                entries: entries
            )
        }
    }

    // MARK: index.pb

    struct Index {
        var name = "", website = "", signingKey = "", listURL: String?
        var sources: [ExternalSource] = []
    }

    static func parseIndex(_ gzipped: Data) throws -> Index {
        var index = Index()
        for (field, value) in try Protobuf.fields(try gunzip(gzipped)) {
            switch (field, value) {
            case (1, .bytes(let b)): index.name = Protobuf.string(b)
            case (3, .bytes(let b)): index.signingKey = Protobuf.string(b)
            case (4, .bytes(let b)):
                for case (1, .bytes(let w)) in try Protobuf.fields(b) { index.website = Protobuf.string(w) }
            case (101, .bytes(let b)): index.sources = try parseExtensionList(b)
            case (102, .bytes(let b)): index.listURL = Protobuf.string(b)
            default: break
            }
        }
        return index
    }

    /// An ExtensionList message (already decompressed).
    static func parseExtensionList(_ data: Data) throws -> [ExternalSource] {
        try Protobuf.fields(data).compactMap { field, value in
            guard field == 1, case .bytes(let b) = value else { return nil }
            return try parseExtension(b)
        }
    }

    private static func parseExtension(_ data: Data) throws -> ExternalSource {
        var item = ExternalSource(name: "", packageName: "", languages: [], versionCode: 0, versionName: "", nsfw: false, sourceCount: 0)
        var langs = Set<String>()
        for (field, value) in try Protobuf.fields(data) {
            switch (field, value) {
            case (1, .bytes(let b)): item.name = Protobuf.string(b)
            case (2, .bytes(let b)): item.packageName = Protobuf.string(b)
            case (3, .bytes(let b)):
                for case (let f, .bytes(let u)) in try Protobuf.fields(b) {
                    if f == 1 { item.apk = Protobuf.string(u) } else if f == 2 { item.icon = Protobuf.string(u) }
                }
            case (5, .varint(let v)): item.versionCode = Int(truncatingIfNeeded: v)
            case (6, .bytes(let b)): item.versionName = Protobuf.string(b)
            // Content rating: 1 safe, 2 mixed, 3 adult.
            case (7, .varint(let v)):
                item.nsfw = v == 3
                item.mixedContent = v == 2
            // A source: 1 its id, 2 its name, 3 its language.
            case (8, .bytes(let b)):
                item.sourceCount += 1
                var entry = ExternalSourceEntry(name: "", lang: "")
                for (f, v) in try Protobuf.fields(b) {
                    switch (f, v) {
                    case (1, .varint(let id)): entry.id = Int64(bitPattern: id)
                    case (2, .bytes(let n)): entry.name = Protobuf.string(n)
                    case (3, .bytes(let l)):
                        entry.lang = Protobuf.string(l)
                        langs.insert(entry.lang)
                    default: break
                    }
                }
                if !entry.name.isEmpty { item.entries.append(entry) }
            default: break
            }
        }
        item.languages = langs.sorted()
        item.sourceCount = max(item.sourceCount, 1)
        guard !item.packageName.isEmpty else { throw ExternalRepoError.unsupported }
        return item
    }

    // MARK: gzip

    /// Strips the gzip header and trailer, then inflates the raw deflate stream.
    static func gunzip(_ data: Data) throws -> Data {
        let b = [UInt8](data)
        guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { throw ExternalRepoError.unsupported }
        var pos = 10
        let flags = b[3]
        if flags & 4 != 0 {
            guard pos + 2 <= b.count else { throw ExternalRepoError.unsupported }
            pos += 2 + Int(b[pos]) + Int(b[pos + 1]) << 8
        }
        for bit: UInt8 in [8, 16] where flags & bit != 0 {
            guard let end = b[min(pos, b.count)...].firstIndex(of: 0) else { throw ExternalRepoError.unsupported }
            pos = end + 1
        }
        if flags & 2 != 0 { pos += 2 }
        guard pos < b.count - 8 else { throw ExternalRepoError.unsupported }
        let size = b[(b.count - 4)...].reversed().reduce(0) { $0 << 8 | Int($1) }
        guard size <= 256 << 20 else { throw ExternalRepoError.unsupported }
        let body = Array(b[pos..<(b.count - 8)])
        var out = [UInt8](repeating: 0, count: max(size, 1))
        let n = compression_decode_buffer(&out, out.count, body, body.count, nil, COMPRESSION_ZLIB)
        guard n > 0 || size == 0 else { throw ExternalRepoError.unsupported }
        return Data(out.prefix(n))
    }
}

/// Just enough proto3 wire format: varints and length-delimited fields; fixed-width fields are skipped.
enum Protobuf {
    enum Value { case varint(UInt64), bytes(Data) }

    static func string(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    static func fields(_ data: Data) throws -> [(Int, Value)] {
        let b = [UInt8](data)
        var pos = 0
        var out: [(Int, Value)] = []
        func varint() throws -> UInt64 {
            var result: UInt64 = 0
            for shift in stride(from: 0, to: 70, by: 7) {
                guard pos < b.count else { throw ExternalRepoError.unsupported }
                let byte = b[pos]
                pos += 1
                if shift < 64 { result |= UInt64(byte & 0x7f) << UInt64(shift) }
                if byte & 0x80 == 0 { return result }
            }
            throw ExternalRepoError.unsupported
        }
        while pos < b.count {
            let tag = try varint()
            let field = Int(truncatingIfNeeded: tag >> 3)
            switch tag & 7 {
            case 0: out.append((field, .varint(try varint())))
            case 1, 5:
                pos += tag & 7 == 1 ? 8 : 4
                guard pos <= b.count else { throw ExternalRepoError.unsupported }
            case 2:
                let length = try varint()
                guard length <= UInt64(b.count - pos) else { throw ExternalRepoError.unsupported }
                out.append((field, .bytes(Data(b[pos..<pos + Int(length)]))))
                pos += Int(length)
            default: throw ExternalRepoError.unsupported
            }
        }
        return out
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
