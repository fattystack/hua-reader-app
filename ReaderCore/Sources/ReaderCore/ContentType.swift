import Foundation

/// What a library item holds: manga (pages of images) or a novel (chapters of text). The Library shows one side at a time.
public enum ContentType: String, Codable, CaseIterable, Sendable, Identifiable {
    case manga
    case novel

    public var id: String { rawValue }

    /// The wording of the Library's title and its Manga / Novels dropdown.
    public var label: String {
        switch self {
        case .manga: "Manga"
        case .novel: "Novels"
        }
    }

    /// A stored raw value. Empty, which every record from before novels existed has, means manga.
    public init(stored: String) {
        self = ContentType(rawValue: stored) ?? .manga
    }

    /// What a record stores: nothing for manga, so old and new manga records look the same.
    public var stored: String { self == .manga ? "" : rawValue }
}

/// Experimental features, each behind a switch under More > Labs. Off by default, so a build ships with them hidden.
public enum Labs {
    /// EPUB novels: import, the text reader, and the Library's Manga / Novels menu.
    public static let novelsKey = "labs.novels"

    public static func novelsEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: novelsKey)
    }
}
