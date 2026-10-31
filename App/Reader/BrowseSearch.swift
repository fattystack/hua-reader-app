import ReaderCore
import SwiftUI

/// Where a Browse row or search hit leads. Each case is a screen Browse already opens.
enum BrowseRoute: Hashable, Sendable {
    case opds(OPDSLocation)
    case book(OPDSBook)
    case komga(KomgaServer)
    case komgaLatest(KomgaServer)
    case komgaSeries(KomgaBooksRoute)
}

extension NavigationPath {
    mutating func push(_ route: BrowseRoute) {
        switch route {
        case .opds(let value): append(value)
        case .book(let value): append(value)
        case .komga(let value): append(value)
        case .komgaLatest(let value): append(KomgaLatestRoute(server: value))
        case .komgaSeries(let value): append(value)
        }
    }
}

extension BrowseSourceKind {
    init(_ kind: ServerKind) {
        switch kind {
        case .opds: self = .opds
        case .komga: self = .komga
        case .kavita: self = .kavita
        }
    }
}

/// Which Browse rows are pinned. Stored on device; pins are not part of a backup.
struct BrowseSourceMemory: Equatable {
    static let pinnedKey = "browse.pinnedSourceIDs"
    static let localID = "local"

    var pinnedIDs: [String]

    static func serverID(_ id: UUID) -> String { "server:\(id.uuidString)" }
    static func externalID(_ pkg: String) -> String { "ext:\(pkg)" }

    static func load() -> BrowseSourceMemory {
        BrowseSourceMemory(pinnedIDs: UserDefaults.standard.stringArray(forKey: pinnedKey) ?? [])
    }

    func save() {
        UserDefaults.standard.set(pinnedIDs, forKey: Self.pinnedKey)
    }

    func pinIndex(_ id: String) -> Int? { pinnedIDs.firstIndex(of: id) }

    func isPinned(_ id: String) -> Bool { pinIndex(id) != nil }

    /// Most recently pinned lands at the front of the Pinned section.
    mutating func togglePin(_ id: String) {
        if let index = pinnedIDs.firstIndex(of: id) { pinnedIDs.remove(at: index) }
        else { pinnedIDs.insert(id, at: 0) }
    }

    mutating func remove(_ id: String) {
        pinnedIDs.removeAll { $0 == id }
    }
}

/// The languages of installed external sources Browse leaves out, chosen from the globe button. Stored on device.
enum BrowseLanguages {
    static let hiddenKey = "browse.hiddenSourceLanguages"

    static func load() -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: hiddenKey) ?? []) }

    static func save(_ hidden: Set<String>) { UserDefaults.standard.set(hidden.sorted(), forKey: hiddenKey) }

    /// "English" for a package's "EN" label; packages with several languages say so.
    static func name(_ label: String) -> String {
        let code = label.trimmingCharacters(in: .whitespaces).lowercased()
        switch code {
        case "": return "Other"
        case "multi", "all": return "Multiple languages"
        default: return Locale.current.localizedString(forLanguageCode: code) ?? label
        }
    }
}

/// A saved server, reduced to plain values so searches can run off the main actor.
struct BrowseSource: Identifiable, Sendable {
    let id: UUID
    let name: String
    let kind: ServerKind
    let source: ServerSource
    let detail: String
    /// The catalog root (OPDS and Kavita) or the Komga server; nil when a Kavita key is missing.
    let route: BrowseRoute?
    let catalogRoot: URL?
    let komga: KomgaServer?

    init?(_ server: ServerRecord) {
        guard let url = URL(string: server.urlString) else { return nil }
        id = server.id
        name = server.name
        kind = server.kind
        source = server.source
        detail = url.host ?? server.urlString
        switch server.kind {
        case .komga:
            let komga = KomgaServer(source: server.source, api: KomgaAPI(base: url), title: server.name)
            self.komga = komga
            catalogRoot = nil
            route = .komga(komga)
        case .kavita:
            komga = nil
            catalogRoot = Keychain.password(for: server.id).map { KavitaAPI(base: url).opds(apiKey: $0) }
            route = catalogRoot.map { .opds(OPDSLocation(source: server.source, url: $0, title: server.name)) }
        case .opds:
            komga = nil
            catalogRoot = url
            route = .opds(OPDSLocation(source: server.source, url: url, title: server.name))
        }
    }
}

struct BrowseHit: Hashable, Sendable, Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let thumbnail: URL?
    let source: ServerSource
    let route: BrowseRoute
}

/// Searches every server at once. A server that fails reports its own error and doesn't affect the others.
enum BrowseSearch {
    static func run(_ term: String, in sources: [BrowseSource]) async -> [SearchGroup<BrowseHit>] {
        let groups = await withTaskGroup(of: SearchGroup<BrowseHit>.self) { tasks in
            for source in sources { tasks.addTask { await search(term, in: source) } }
            return await tasks.reduce(into: []) { $0.append($1) }
        }
        return SearchGroup.merge(groups, order: sources.map(\.id))
    }

    private static func search(_ term: String, in source: BrowseSource) async -> SearchGroup<BrowseHit> {
        var group = SearchGroup<BrowseHit>(id: source.id, name: source.name)
        do { group.items = try await hits(term, in: source) } catch { group.error = LoadFailure.reason(error) }
        return group
    }

    private static func hits(_ term: String, in source: BrowseSource) async throws -> [BrowseHit] {
        if let komga = source.komga {
            let page: KomgaPage<KomgaSeries> = try await komgaGet(komga.api.searchSeries(term), source: source.source)
            return page.content.map { series in
                BrowseHit(
                    id: "\(source.id)/\(series.id)", title: series.title,
                    subtitle: "\(series.booksCount) \(series.booksCount == 1 ? "book" : "books")",
                    thumbnail: komga.api.seriesThumbnail(series.id), source: source.source,
                    route: .komgaSeries(KomgaBooksRoute(server: komga, series: series))
                )
            }
        }
        // OPDS and Kavita: follow the root feed's search link. A catalog without one is skipped.
        guard let root = source.catalogRoot, var search = try await ServerClient.feed(root, source: source.source).search else { return [] }
        if case .description(let url) = search {
            let data = try await ServerClient.data(url, source: source.source)
            guard let template = OPDSParser.openSearchTemplate(data) else { throw OPDSError.notOPDS }
            search = .template(template, base: url)
        }
        guard let url = search.url(for: term) else { throw OPDSError.notOPDS }
        return try await ServerClient.feed(url, source: source.source).entries.map { entry in
            let folder = entry.acquisitions.isEmpty ? entry.navigation : nil
            return BrowseHit(
                id: "\(source.id)/\(entry.id)", title: entry.title, subtitle: entry.author, thumbnail: entry.thumbnail,
                source: source.source,
                route: folder.map { .opds(OPDSLocation(source: source.source, url: $0, title: entry.title)) }
                    ?? .book(OPDSBook(source: source.source, entry: entry, series: source.name))
            )
        }
    }
}
