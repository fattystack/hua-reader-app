import Foundation

/// A Browse source's type. v4 lists every type together; the type still answers a typed filter ("komga", "external").
public enum BrowseSourceKind: String, Sendable, Equatable {
    case local, komga, kavita, opds, external

    /// The name a filter matches on, and what a settings page calls the type.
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

    public var isPinned: Bool { pinIndex != nil }

    public init(id: String, name: String, detail: String, kind: BrowseSourceKind, pinIndex: Int?) {
        self.id = id
        self.name = name
        self.detail = detail
        self.kind = kind
        self.pinIndex = pinIndex
    }
}

/// A headed group of Browse rows: Pinned, then Manga sources.
public struct BrowseCatalogSection: Identifiable, Equatable, Sendable {
    public enum Group: String, Sendable, Equatable {
        case pinned, all

        public var title: String {
            switch self {
            case .pinned: "Pinned"
            case .all: "Manga sources"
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

/// Groups Browse the way the v4 source list does: pinned sources first, then every other source in one list.
public enum BrowseCatalog {
    /// Sections for `entries`. A pinned source is listed once, under Pinned, not again under Manga sources.
    /// Manga sources puts Files first and the rest in name order.
    /// `query` narrows every section by name, detail, type title, or type id ("local", "komga", …). Empty sections are dropped.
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
        let rest = entries.filter { !$0.isPinned }.sorted(by: byPlace)
        var sections: [BrowseCatalogSection] = []
        if !pinned.isEmpty { sections.append(BrowseCatalogSection(group: .pinned, entries: pinned)) }
        if !rest.isEmpty { sections.append(BrowseCatalogSection(group: .all, entries: rest)) }
        return sections
    }

    private static func matches(_ entry: BrowseCatalogEntry, term: String) -> Bool {
        contains(entry.name, term) || contains(entry.detail, term)
            || contains(entry.kind.title, term) || contains(entry.kind.rawValue, term)
    }

    private static func contains(_ text: String, _ term: String) -> Bool {
        text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Files on this device leads Manga sources; everything else follows by name.
    private static func byPlace(_ lhs: BrowseCatalogEntry, _ rhs: BrowseCatalogEntry) -> Bool {
        if (lhs.kind == .local) != (rhs.kind == .local) { return lhs.kind == .local }
        return byName(lhs, rhs)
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
}
