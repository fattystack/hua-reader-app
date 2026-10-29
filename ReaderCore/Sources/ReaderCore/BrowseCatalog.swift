import Foundation

/// A Browse source's type. Pinned and recent are placement, not types.
public enum BrowseSourceKind: String, Sendable, Equatable {
    case local, komga, kavita, opds, external

    /// The section title used when this type is shown on its own.
    public var title: String {
        switch self {
        case .local: "On This Device"
        case .komga: "Komga"
        case .kavita: "Kavita"
        case .opds: "OPDS"
        case .external: "External"
        }
    }
}

/// One row Browse can show: a server, an installed external source, or Files on this device.
public struct BrowseCatalogEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let detail: String
    public let kind: BrowseSourceKind
    /// Place in the pinned list. Nil when the source is not pinned. Lower comes first.
    public let pinIndex: Int?
    /// When the source was last opened. Nil when it never has been.
    public let openedAt: Date?

    public var isPinned: Bool { pinIndex != nil }

    public init(id: String, name: String, detail: String, kind: BrowseSourceKind, pinIndex: Int?, openedAt: Date?) {
        self.id = id
        self.name = name
        self.detail = detail
        self.kind = kind
        self.pinIndex = pinIndex
        self.openedAt = openedAt
    }
}

/// A headed group of Browse rows. Pinned, then recent, then one section per source type.
public struct BrowseCatalogSection: Identifiable, Equatable, Sendable {
    public enum Group: String, Sendable, Equatable {
        case pinned, recent, local, komga, kavita, opds, external

        public var title: String {
            switch self {
            case .pinned: "Pinned"
            case .recent: "Recent"
            case .local: BrowseSourceKind.local.title
            case .komga: BrowseSourceKind.komga.title
            case .kavita: BrowseSourceKind.kavita.title
            case .opds: BrowseSourceKind.opds.title
            case .external: BrowseSourceKind.external.title
            }
        }

        fileprivate init(_ kind: BrowseSourceKind) {
            switch kind {
            case .local: self = .local
            case .komga: self = .komga
            case .kavita: self = .kavita
            case .opds: self = .opds
            case .external: self = .external
            }
        }
    }

    public let group: Group
    public let entries: [BrowseCatalogEntry]
    public var id: String { group.rawValue }
    public var title: String { group.title }

    public init(group: Group, entries: [BrowseCatalogEntry]) {
        self.group = group
        self.entries = entries
    }
}

/// Groups Browse the way the v3 source list does: pinned, then recently opened, then by type.
public enum BrowseCatalog {
    /// How many recently opened sources stay in Recent. Older ones fall back to their type.
    public static let recentLimit = 5

    /// The type order under the leading sections, matching the v3 Browse frame.
    public static let typeOrder: [BrowseSourceKind] = [.local, .komga, .kavita, .opds, .external]

    /// Sections for `entries`. A pinned or recent source is listed once, in that leading section, not again under its type.
    /// `query` narrows every section by name, detail, type title, or type id ("local", "komga", …). Empty sections are dropped.
    /// Filtering does not move a source into a different section.
    public static func sections(_ entries: [BrowseCatalogEntry], matching query: String) -> [BrowseCatalogSection] {
        let placed = place(entries)
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return placed }
        return placed.compactMap { section in
            let kept = section.entries.filter { matches($0, term: term) }
            return kept.isEmpty ? nil : BrowseCatalogSection(group: section.group, entries: kept)
        }
    }

    private static func place(_ entries: [BrowseCatalogEntry]) -> [BrowseCatalogSection] {
        let pinned = entries.filter(\.isPinned).sorted(by: byPin)
        let pinnedIDs = Set(pinned.map(\.id))
        let recent = entries
            .filter { !pinnedIDs.contains($0.id) && $0.openedAt != nil }
            .sorted(by: byRecent)
            .prefix(recentLimit)
        let recentIDs = Set(recent.map(\.id))
        let rest = entries.filter { !pinnedIDs.contains($0.id) && !recentIDs.contains($0.id) }

        var sections: [BrowseCatalogSection] = []
        if !pinned.isEmpty { sections.append(BrowseCatalogSection(group: .pinned, entries: pinned)) }
        if !recent.isEmpty { sections.append(BrowseCatalogSection(group: .recent, entries: Array(recent))) }
        for kind in typeOrder {
            let rows = rest.filter { $0.kind == kind }.sorted(by: byName)
            if !rows.isEmpty { sections.append(BrowseCatalogSection(group: .init(kind), entries: rows)) }
        }
        return sections
    }

    private static func matches(_ entry: BrowseCatalogEntry, term: String) -> Bool {
        contains(entry.name, term) || contains(entry.detail, term)
            || contains(entry.kind.title, term) || contains(entry.kind.rawValue, term)
    }

    private static func contains(_ text: String, _ term: String) -> Bool {
        text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private static func byName(_ lhs: BrowseCatalogEntry, _ rhs: BrowseCatalogEntry) -> Bool {
        let order = naturalCompare(lhs.name, rhs.name)
        if order == 0 { return lhs.id < rhs.id }
        return order < 0
    }

    private static func byPin(_ lhs: BrowseCatalogEntry, _ rhs: BrowseCatalogEntry) -> Bool {
        let left = lhs.pinIndex ?? .max
        let right = rhs.pinIndex ?? .max
        if left != right { return left < right }
        return byName(lhs, rhs)
    }

    private static func byRecent(_ lhs: BrowseCatalogEntry, _ rhs: BrowseCatalogEntry) -> Bool {
        let left = lhs.openedAt ?? .distantPast
        let right = rhs.openedAt ?? .distantPast
        if left != right { return left > right }
        return byName(lhs, rhs)
    }
}
