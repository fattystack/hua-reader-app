import Foundation

/// One server's answer to a Browse search: its hits, or the reason it couldn't answer.
public struct SearchGroup<Item: Hashable & Sendable>: Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var items: [Item]
    public var error: String?

    public init(id: UUID, name: String, items: [Item] = [], error: String? = nil) {
        self.id = id
        self.name = name
        self.items = items
        self.error = error
    }

    /// Groups in the order the servers are listed (searches finish in any order). Servers with no hits and no error are dropped.
    public static func merge(_ groups: [SearchGroup], order: [UUID]) -> [SearchGroup] {
        groups
            .filter { !$0.items.isEmpty || $0.error != nil }
            .sorted { (order.firstIndex(of: $0.id) ?? .max) < (order.firstIndex(of: $1.id) ?? .max) }
    }
}

extension OPDSFeed {
    /// The "New", "Latest" or "Recently added" sub-catalog of a root feed, if it has one.
    // shortcut: matched by title, since entries don't keep their rel; upgrade if a server needs the sort/new rel.
    public var latest: OPDSEntry? {
        entries.first {
            $0.navigation != nil && $0.acquisitions.isEmpty
                && $0.title.range(of: #"\b(new|latest|recent(ly)?)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }
}
