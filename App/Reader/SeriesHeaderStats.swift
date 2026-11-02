import ReaderCore
import SwiftUI

/// The numbers a source gives a series, under the status line in the series page's header: the rating as five stars and a
/// score out of 5, then the rank, bookmarks and views, each behind a small symbol. They wrap onto a second line when the
/// column beside the cover is too narrow. The description no longer repeats them.
struct SeriesHeaderStatsRow: View {
    let stats: SeriesStats
    @Environment(\.seriesAccent) private var accent

    var body: some View {
        ChipFlow(spacing: 12, lineSpacing: 4) {
            if let rating = stats.rating { ratingItem(rating) }
            if let rank = stats.rank { item("trophy.fill", rank, label: "Ranked \(rank)") }
            if let followers = stats.followers { item("bookmark.fill", followers, label: "\(followers) bookmarks") }
            if let views = stats.views { item("eye.fill", views, label: "\(views) views") }
        }
        .font(Theme.caption)
        .foregroundStyle(Theme.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func ratingItem(_ rating: SeriesStats.Rating) -> some View {
        let score = rating.stars.formatted(.number.precision(.fractionLength(1...2)))
        return HStack(spacing: 5) {
            StarRating(stars: rating.stars, fill: accent)
            Text(verbatim: score).foregroundStyle(Theme.tertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rated \(score) out of 5")
    }

    private func item(_ symbol: String, _ value: String, label: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).imageScale(.small)
            Text(verbatim: value)
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

/// Five stars, filled from the leading edge to `stars` (0...5): 4.3 is four full stars and a third of the fifth.
struct StarRating: View {
    let stars: Double
    let fill: Color

    var body: some View {
        HStack(spacing: 1.5) {
            ForEach(0..<5, id: \.self) { index in
                let amount = min(max(stars - Double(index), 0), 1)
                Image(systemName: "star.fill")
                    .foregroundStyle(Theme.secondary.opacity(0.35))
                    .overlay {
                        Image(systemName: "star.fill")
                            .foregroundStyle(fill)
                            .mask(alignment: .leading) {
                                Rectangle().scaleEffect(x: amount, y: 1, anchor: .leading)
                            }
                    }
            }
        }
        .imageScale(.small)
        .accessibilityHidden(true)
    }
}
