import Foundation

/// One of an extension's own search filters, as its `getFilterList()` builds it (mihon's `Filter` kinds). The filter
/// sheet changes the states and hands the list back; the engine puts each state on the source's own filter at the same
/// place, because extensions find their filters by class.
///
/// The JSON is the engine's: `type` and `name`, then `text`, `checked`, `state`, `values`, `sort` or `filters` for the
/// kinds that have them.
public struct SourceFilter: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case header, separator, text, checkbox, tristate, select, sort, group
        /// A filter of a kind the app doesn't show. It keeps its place so the ones after it still line up.
        case other
    }

    /// A Sort filter's choice: one of `values` and its direction.
    public struct SortChoice: Codable, Hashable, Sendable {
        public var index: Int
        public var ascending: Bool

        public init(index: Int, ascending: Bool) {
            self.index = index
            self.ascending = ascending
        }
    }

    public var kind: Kind
    public var name: String
    /// A Text filter's text.
    public var text = ""
    /// A CheckBox's state.
    public var checked = false
    /// A Select's chosen index into `values`, or a TriState's state (0 ignore, 1 include, 2 exclude).
    public var state = 0
    /// A Select's or Sort's options, as the source labels them.
    public var values: [String] = []
    /// A Sort's choice. Nil when the source starts with none chosen.
    public var sort: SortChoice?
    /// A Group's filters.
    public var filters: [SourceFilter] = []

    public init(
        kind: Kind, name: String, text: String = "", checked: Bool = false, state: Int = 0,
        values: [String] = [], sort: SortChoice? = nil, filters: [SourceFilter] = []
    ) {
        self.kind = kind
        self.name = name
        self.text = text
        self.checked = checked
        self.state = state
        self.values = values
        self.sort = sort
        self.filters = filters
    }

    private enum CodingKeys: String, CodingKey { case type, name, text, checked, state, values, sort, filters }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = Kind(rawValue: try c.decodeIfPresent(String.self, forKey: .type) ?? "") ?? .other
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        checked = try c.decodeIfPresent(Bool.self, forKey: .checked) ?? false
        state = try c.decodeIfPresent(Int.self, forKey: .state) ?? 0
        values = try c.decodeIfPresent([String].self, forKey: .values) ?? []
        sort = try c.decodeIfPresent(SortChoice.self, forKey: .sort)
        filters = try c.decodeIfPresent([SourceFilter].self, forKey: .filters) ?? []
    }

    /// Only the keys the kind has, so a list handed back stays small (a genre group can hold hundreds of boxes).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind.rawValue, forKey: .type)
        try c.encode(name, forKey: .name)
        switch kind {
        case .text: try c.encode(text, forKey: .text)
        case .checkbox: try c.encode(checked, forKey: .checked)
        case .tristate: try c.encode(state, forKey: .state)
        case .select:
            try c.encode(values, forKey: .values)
            try c.encode(state, forKey: .state)
        case .sort:
            try c.encode(values, forKey: .values)
            try c.encode(sort, forKey: .sort)
        case .group: try c.encode(filters, forKey: .filters)
        case .header, .separator, .other: break
        }
    }

    /// A TriState's state as the app's include / exclude / any.
    public var triState: TriFilter {
        get { TriFilter(rawValue: state) ?? .any }
        set { state = newValue.rawValue }
    }

    /// A Select's chosen label.
    public var selectedValue: String? { values.indices.contains(state) ? values[state] : nil }

    /// Tapping a Sort option, as mihon does: the chosen one flips its direction, another becomes the choice and keeps
    /// the current direction (ascending when nothing was chosen).
    public mutating func chooseSort(_ index: Int) {
        guard values.indices.contains(index) else { return }
        if let sort, sort.index == index {
            self.sort = SortChoice(index: index, ascending: !sort.ascending)
        } else {
            self.sort = SortChoice(index: index, ascending: sort?.ascending ?? true)
        }
    }

    /// Kinds the sheet draws. A group shows when it has something to show.
    public var isShown: Bool {
        switch kind {
        case .other: false
        case .group: filters.contains(where: \.isShown)
        default: true
        }
    }

    /// The same filter as `other`, ignoring state: kind, name, and for a Select or Sort the same options.
    func matches(_ other: SourceFilter) -> Bool {
        guard kind == other.kind, name == other.name else { return false }
        switch kind {
        case .select, .sort: return values == other.values
        default: return true
        }
    }

    /// Puts `saved`'s states on `fresh`, the list the source builds now, the way Komikku reopens a saved search: by
    /// place, and only where the kind and name (and a select's options) still match. Everything else keeps the
    /// source's default, so a source that changed its filters since the search was saved still searches.
    public static func applying(_ saved: [SourceFilter], to fresh: [SourceFilter]) -> [SourceFilter] {
        var out = fresh
        for i in out.indices where i < saved.count && out[i].matches(saved[i]) {
            let old = saved[i]
            switch out[i].kind {
            case .text: out[i].text = old.text
            case .checkbox: out[i].checked = old.checked
            case .tristate: out[i].state = (0...2).contains(old.state) ? old.state : out[i].state
            case .select: out[i].state = out[i].values.indices.contains(old.state) ? old.state : out[i].state
            case .sort:
                if let choice = old.sort, out[i].values.indices.contains(choice.index) { out[i].sort = choice }
                if old.sort == nil { out[i].sort = nil }
            case .group: out[i].filters = applying(old.filters, to: out[i].filters)
            case .header, .separator, .other: break
            }
        }
        return out
    }

    /// `filters` with the source's own filter for `genre` turned on, as mihon's `searchGenre` does when a genre on a
    /// series page is tapped. In list order, the first match wins: a checkbox or tri-state inside a group (at any depth)
    /// is checked or included, or a select's option is chosen. Names match ignoring case, accents, spaces and
    /// punctuation, so "School Life" finds "School-Life" and "Sci-fi" finds "Sci Fi". Nil when the source has no
    /// filter by that name; it is then only a text search.
    public static func selectingGenre(_ genre: String, in filters: [SourceFilter]) -> [SourceFilter]? {
        let key = genreKey(genre)
        guard !key.isEmpty else { return nil }
        var out = filters
        return select(key, in: &out, insideGroup: false) ? out : nil
    }

    private static func select(_ key: String, in list: inout [SourceFilter], insideGroup: Bool) -> Bool {
        for i in list.indices {
            switch list[i].kind {
            case .checkbox where insideGroup && genreKey(list[i].name) == key:
                list[i].checked = true
                return true
            case .tristate where insideGroup && genreKey(list[i].name) == key:
                list[i].triState = .include
                return true
            case .select:
                if let index = list[i].values.firstIndex(where: { genreKey($0) == key }) {
                    list[i].state = index
                    return true
                }
            case .group:
                if select(key, in: &list[i].filters, insideGroup: true) { return true }
            default: break
            }
        }
        return false
    }

    /// A name reduced to its letters and digits, lowercased and without accents.
    static func genreKey(_ name: String) -> String {
        String(String.UnicodeScalarView(
            name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .unicodeScalars.filter(CharacterSet.alphanumerics.contains)
        ))
    }
}

/// A source search kept under a name, as Komikku's saved searches: the query and the filter states.
public struct SavedSourceSearch: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var query: String
    public var filters: [SourceFilter]

    public init(id: UUID = UUID(), name: String, query: String, filters: [SourceFilter]) {
        self.id = id
        self.name = name
        self.query = query
        self.filters = filters
    }

    /// Adds `search`, replacing one with the same name (any case), and keeps the list in name order as Komikku does.
    public static func adding(_ search: SavedSourceSearch, to list: [SavedSourceSearch]) -> [SavedSourceSearch] {
        (list.filter { $0.name.caseInsensitiveCompare(search.name) != .orderedSame } + [search])
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
