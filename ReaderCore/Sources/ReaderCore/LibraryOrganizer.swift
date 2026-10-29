import Foundation

public enum LibrarySort: String, Codable, CaseIterable, Sendable, Identifiable {
    case title
    case lastRead
    case dateAdded

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .title: "Title"
        case .lastRead: "Last Read"
        case .dateAdded: "Date Added"
        }
    }
}

public struct LibraryItem: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var addedAt: Date
    public var lastReadAt: Date?
    public var categoryID: String?
    public var source: String
    /// Pages not yet reached; 0 once finished.
    public var pagesLeft: Int

    public var isUnread: Bool { pagesLeft > 0 }

    public init(
        id: String, title: String, addedAt: Date, lastReadAt: Date?, categoryID: String?,
        source: String = "", pagesLeft: Int = 0
    ) {
        self.source = source
        self.pagesLeft = pagesLeft
        self.id = id
        self.title = title
        self.addedAt = addedAt
        self.lastReadAt = lastReadAt
        self.categoryID = categoryID
    }
}

public enum CategoryFilter: Equatable, Sendable {
    case all
    case uncategorized
    case category(String)

    public var storageKey: String {
        switch self {
        case .all: "all"
        case .uncategorized: "uncategorized"
        case .category(let id): "category:\(id)"
        }
    }

    /// Whether something in `categoryID` (nil: no category) shows under this filter.
    public func includes(categoryID: String?) -> Bool {
        switch self {
        case .all: true
        case .uncategorized: categoryID == nil
        case .category(let id): categoryID == id
        }
    }

    public static func from(storageKey: String) -> CategoryFilter {
        if storageKey == "uncategorized" { return .uncategorized }
        if storageKey.hasPrefix("category:") {
            let id = String(storageKey.dropFirst("category:".count))
            if !id.isEmpty { return .category(id) }
        }
        return .all
    }
}

public enum CategoryName {
    /// Trimmed name, or nil when it is empty or longer than 40 characters.
    public static func normalized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 40 else { return nil }
        return trimmed
    }
}

public enum LibraryOrganizer {
    public static func arrange(
        _ items: [LibraryItem],
        filter: CategoryFilter,
        sort: LibrarySort,
        query: String,
        unreadOnly: Bool = false,
        source: String? = nil
    ) -> [LibraryItem] {
        sorted(filtered(items, filter: filter, query: query, unreadOnly: unreadOnly, source: source), by: sort)
    }

    public static func filtered(
        _ items: [LibraryItem],
        filter: CategoryFilter,
        query: String,
        unreadOnly: Bool = false,
        source: String? = nil
    ) -> [LibraryItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            guard filter.includes(categoryID: item.categoryID) else { return false }
            if unreadOnly, !item.isUnread { return false }
            if let source, item.source != source { return false }
            guard !trimmed.isEmpty else { return true }
            return item.title.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    public static func sorted(_ items: [LibraryItem], by sort: LibrarySort) -> [LibraryItem] {
        switch sort {
        case .title:
            return items.sorted { lhs, rhs in
                let order = naturalCompare(lhs.title, rhs.title)
                if order == 0 { return lhs.id < rhs.id }
                return order < 0
            }
        case .lastRead:
            return items.sorted { lhs, rhs in
                switch (lhs.lastReadAt, rhs.lastReadAt) {
                case let (left?, right?) where left != right:
                    return left > right
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                default:
                    if lhs.addedAt != rhs.addedAt { return lhs.addedAt > rhs.addedAt }
                    return lhs.id < rhs.id
                }
            }
        case .dateAdded:
            return items.sorted { lhs, rhs in
                if lhs.addedAt != rhs.addedAt { return lhs.addedAt > rhs.addedAt }
                return lhs.id < rhs.id
            }
        }
    }

    public static func recentlyRead(_ items: [LibraryItem]) -> [LibraryItem] {
        items
            .filter { $0.lastReadAt != nil }
            .sorted { lhs, rhs in
                let left = lhs.lastReadAt ?? .distantPast
                let right = rhs.lastReadAt ?? .distantPast
                if left != right { return left > right }
                return lhs.id < rhs.id
            }
    }

    /// Splits items (already newest first) into calendar-day groups, keeping order.
    public static func groupedByDay(_ items: [LibraryItem], calendar: Calendar = .current) -> [(day: Date, items: [LibraryItem])] {
        var groups: [(day: Date, items: [LibraryItem])] = []
        for item in items {
            guard let read = item.lastReadAt else { continue }
            let day = calendar.startOfDay(for: read)
            if let last = groups.last, last.day == day {
                groups[groups.count - 1].items.append(item)
            } else {
                groups.append((day, [item]))
            }
        }
        return groups
    }
}
