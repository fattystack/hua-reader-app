import Foundation

/// The numbers a source puts in a series description ("Rank: #3 • Rating: 9.91 • Bookmarks: 117.8K"), sorted into those
/// the series page's header shows (a rating as stars, a rank, a bookmark count, a view count) and the rest, which stay in
/// the description.
public struct SeriesStats: Equatable, Sendable {
    public struct Rating: Equatable, Sendable {
        /// The score on a five-star scale, 0...5.
        public var stars: Double
        /// What the source wrote, "9.91".
        public var text: String
    }

    public var rating: Rating?
    /// "#3".
    public var rank: String?
    /// Bookmarks, follows or favourites: "117.8K".
    public var followers: String?
    public var views: String?
    /// Stats the header does not show, in the source's order: unknown labels, a second of a kind, and any with no number
    /// ("Rating: N/A", "Bookmarks: none").
    public var other: [SeriesDescription.Stat] = []

    /// True when the header has nothing to show.
    public var isEmpty: Bool { rating == nil && rank == nil && followers == nil && views == nil }

    private enum Kind { case rating, rank, followers, views }

    private static let kinds: [String: Kind] = [
        "rating": .rating, "ratings": .rating, "score": .rating, "user rating": .rating, "average rating": .rating,
        "rank": .rank, "ranking": .rank,
        "bookmarks": .followers, "bookmarked": .followers, "followers": .followers, "follows": .followers,
        "favorites": .followers, "favourites": .followers, "subscribers": .followers,
        "views": .views, "total views": .views,
    ]

    public init(_ stats: [SeriesDescription.Stat]) {
        for stat in stats {
            let value = stat.value.trimmingCharacters(in: .whitespaces)
            switch Self.kinds[stat.label.trimmingCharacters(in: .whitespaces).lowercased()] {
            case .rating? where rating == nil:
                if let stars = Self.stars(value) { rating = Rating(stars: stars, text: value) } else { other.append(stat) }
            case .rank? where rank == nil:
                // "#3" or "3"; "N/A" has no place behind the trophy.
                let number = value.hasPrefix("#") ? String(value.dropFirst()) : value
                if number.first?.isNumber == true, number.allSatisfy({ $0.isNumber || $0 == "," }) {
                    rank = "#" + number
                } else {
                    other.append(stat)
                }
            case .followers? where followers == nil && Self.hasDigit(value):
                followers = value
            case .views? where views == nil && Self.hasDigit(value):
                views = value
            default:
                other.append(stat)
            }
        }
    }

    /// "117.8K" has a count in it; "N/A" has nothing to put behind a symbol.
    private static func hasDigit(_ value: String) -> Bool { value.contains(where: \.isNumber) }

    private static let score = try! NSRegularExpression(pattern: #"^(\d+(?:[.,]\d+)?)\s*(?:(%)|/\s*(\d+(?:[.,]\d+)?))?"#)

    /// "9.91" as stars out of five, or nil when the value does not start with a number.
    /// "4.5/5" and "8.7 / 10" say their scale, and "92%" is out of 100.
    /// shortcut: a bare number is taken as out of 5 up to 5, out of 10 up to 10 and out of 100 above that, so a site that
    /// scores out of 10 and gives a series 4.2 shows 4.2 stars rather than 2.1.
    static func stars(_ value: String) -> Double? {
        guard let match = score.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { return nil }
        func capture(_ group: Int) -> Double? {
            Range(match.range(at: group), in: value).flatMap { Double(value[$0].replacingOccurrences(of: ",", with: ".")) }
        }
        guard let number = capture(1) else { return nil }
        let scale: Double
        if match.range(at: 2).location != NSNotFound {
            scale = 100
        } else if let out = capture(3) {
            scale = out
        } else if number <= 5 {
            scale = 5
        } else if number <= 10 {
            scale = 10
        } else if number <= 100 {
            scale = 100
        } else {
            return nil
        }
        guard scale > 0 else { return nil }
        return min(max(number * 5 / scale, 0), 5)
    }
}
