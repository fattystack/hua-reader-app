import ReaderCore
import SwiftUI

/// Settings keys and names for "Title Languages" (More > Browse).
enum TitleLanguages {
    /// Comma-joined language codes; empty means English plus the device language.
    static let languagesKey = "titleLanguages"
    static let hideOriginalKey = "titleLanguagesHideOriginal"

    static func name(_ tag: String) -> String {
        tag == "und" ? "Other" : Locale.current.localizedString(forLanguageCode: tag) ?? tag
    }
}

/// What the About section of a series page shows, whatever the source.
struct SeriesAboutInfo {
    var title: String
    var author: String?
    var artist: String?
    var status: String?
    var sourceName: String?
    var sourceLanguage: String?
    var genres: [String] = []
    var summary = ""
    var alternativeTitles: [String] = []
    /// "Rank: #3" style numbers a source puts at the top of the description. The rating, rank, bookmarks and views are drawn
    /// in the header (`headerStats`); any others are listed under the summary (`descriptionStats`).
    var stats: [SeriesDescription.Stat] = []

    func titles(languages: String, hideOriginal: Bool) -> (shown: [String], hidden: [String]) {
        TitlePreferences(stored: languages, hideOriginalLanguage: hideOriginal).split(alternativeTitles, sourceLanguage: sourceLanguage)
    }

    /// The stats the header shows: the rating as stars, the rank, bookmarks and views.
    var headerStats: SeriesStats { SeriesStats(stats) }

    /// The stats the header does not show, which stay in the description.
    var descriptionStats: [SeriesDescription.Stat] { headerStats.other }

    /// A summary, stats or alternative titles: something for the description to show above the genres.
    var hasDescription: Bool { !(summary.isEmpty && alternativeTitles.isEmpty && descriptionStats.isEmpty) }
}

/// Lays children out left to right and wraps to a new line when a row is full. Each child is centred in the height of its row.
struct ChipFlow: Layout {
    var spacing: CGFloat
    /// Between wrapped lines; `spacing` when nil.
    var lineSpacing: CGFloat?

    private func rows(_ subviews: Subviews, width: CGFloat) -> [[Subviews.Element]] {
        var rows: [[Subviews.Element]] = [[]]
        var x: CGFloat = 0
        for view in subviews {
            let w = view.sizeThatFits(.unspecified).width
            if x > 0, x + w > width { rows.append([]); x = 0 }
            rows[rows.count - 1].append(view)
            x += w + spacing
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews, width: proposal.width ?? .infinity)
        let heights = rows.map { $0.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0 }
        let gaps = (lineSpacing ?? spacing) * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? 0, height: heights.reduce(0, +) + gaps)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX
            let height = row.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
            for view in row {
                let size = view.sizeThatFits(.unspecified)
                view.place(at: CGPoint(x: x, y: y + (height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += height + (lineSpacing ?? spacing)
        }
    }
}

/// The look of something that is held rather than tapped (a title, a genre): it dims while the finger is down.
struct DimOnPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}

/// The description and the genres, on the series page itself; there is no page of their own.
///
/// Folded, the description is three lines whose last one fades out under a chevron, and the genres are one row of chips that
/// scrolls sideways. A tap on the description or the chevron unfolds it in place: the whole summary, any source stats the
/// header does not show ("Status: Ongoing"), then "Alternative titles:" with one title per line, and the chips wrap onto as
/// many lines as they need. A tap on the unfolded text folds it again. The titles listed are those in the reader's languages
/// (More > Advanced > Title languages); "Show all N titles" under them lists every one.
///
/// Holding a genre runs `searchGenre` (the series' own source, searched for it); holding an alternative title runs
/// `searchTitle` (every source). Nil leaves that hold out. Shows nothing for a series without metadata.
struct SeriesAboutSection: View {
    let info: SeriesAboutInfo
    var searchTitle: ((String) -> Void)?
    var searchGenre: ((String) -> Void)?
    @AppStorage(TitleLanguages.languagesKey) private var languages = ""
    @AppStorage(TitleLanguages.hideOriginalKey) private var hideOriginal = false
    @Environment(\.seriesAccent) private var accent
    @State private var expanded = false
    /// "Show all N titles" was tapped: every alternative title is listed, not only those in the reader's languages.
    @State private var allTitles = false
    /// The folded text at three lines and in full, measured off screen at the same width.
    @State private var foldedHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0
    /// The chips' width and the row's: the row is cut off when the chips are wider.
    @State private var chipsWidth: CGFloat = 0
    @State private var rowWidth: CGFloat = 0
    @ScaledMetric(relativeTo: .subheadline) private var fadeHeight: CGFloat = 26
    @ScaledMetric(relativeTo: .subheadline) private var paragraphGap: CGFloat = 14

    var body: some View {
        if info.hasDescription || !info.genres.isEmpty {
            let split = info.titles(languages: languages, hideOriginal: hideOriginal)
            let titles = allTitles ? info.alternativeTitles : split.shown
            let moreTitles = allTitles ? 0 : split.hidden.count
            let text = Self.foldedText(info, titles: titles, moreTitles: moreTitles)
            let textCut = fullHeight > foldedHeight + 1
            // Something is out of sight while folded: the end of the text, chips past the edge, or titles in other languages.
            let canUnfold = textCut || (info.hasDescription && chipsWidth > rowWidth + 1) || moreTitles > 0
            VStack(alignment: .leading, spacing: 16) {
                if info.hasDescription {
                    description(text: text, titles: titles, moreTitles: moreTitles, textCut: textCut, canUnfold: canUnfold)
                        .padding(.horizontal, Theme.margin)
                }
                if !info.genres.isEmpty {
                    // With no description there is nothing to unfold, so the chips wrap from the start.
                    genres(wrapped: expanded || !info.hasDescription)
                }
            }
            .padding(.top, 24)
        }
    }

    /// The description as one text, the way a source writes it: the summary, the stats, then the titles under a heading.
    /// Folded, this is what shows (three lines of it), and what VoiceOver reads.
    static func foldedText(_ info: SeriesAboutInfo, titles: [String], moreTitles: Int) -> String {
        var parts: [String] = []
        if !info.summary.isEmpty { parts.append(info.summary) }
        let stats = info.descriptionStats
        if !stats.isEmpty { parts.append(stats.map { "\($0.label): \($0.value)" }.joined(separator: "\n")) }
        if !titles.isEmpty || moreTitles > 0 {
            parts.append((["Alternative titles:"] + titles.map { "- " + $0 }).joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    // MARK: Description

    /// `textCut`: the text runs past three lines, so its last line fades under the chevron. `canUnfold` with the text whole
    /// (only chips or titles are out of sight) puts the chevron under the text instead.
    private func description(text: String, titles: [String], moreTitles: Int, textCut: Bool, canUnfold: Bool) -> some View {
        VStack(spacing: 0) {
            if expanded {
                unfolded(titles: titles, moreTitles: moreTitles)
                chevron
            } else {
                Text(text)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .mask { fade(textCut) }
                    // Before the overlay: after it, this would replace the chevron's own identifier.
                    .accessibilityIdentifier("series-description")
                    .overlay(alignment: .bottom) { if textCut { chevron } }
                    .contentShape(Rectangle())
                    .onTapGesture { if canUnfold { toggle() } }
                    .accessibilityAction { if canUnfold { toggle() } }
                // Not before the text is measured: most text turns out cut, and the chevron would jump onto it.
                if canUnfold, !textCut, fullHeight > 0 { chevron }
            }
        }
        .font(.subheadline)
        .lineSpacing(1)
        .foregroundStyle(Theme.bodyText)
        .background(alignment: .top) { measure(text) }
    }

    /// Opaque, with the last line fading to nothing when there is more below it.
    private func fade(_ on: Bool) -> some View {
        VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .black.opacity(on ? 0 : 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: fadeHeight)
        }
    }

    /// Down while folded, over the faded line; up under the unfolded text.
    private var chevron: some View {
        Button(action: toggle) {
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.label)
                .frame(maxWidth: .infinity, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "Show less" : "Show more")
        .accessibilityIdentifier("description-toggle")
    }

    private func unfolded(titles: [String], moreTitles: Int) -> some View {
        VStack(alignment: .leading, spacing: paragraphGap) {
            if !info.summary.isEmpty {
                Text(info.summary).accessibilityIdentifier("series-summary")
            }
            let stats = info.descriptionStats
            if !stats.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
                        Text(verbatim: "\(stat.label): \(stat.value)")
                    }
                }
            }
            if !titles.isEmpty || moreTitles > 0 {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Alternative titles:")
                    ForEach(Array(titles.enumerated()), id: \.offset) { _, title in titleLine(title) }
                    if moreTitles > 0 { showAllTitles }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
    }

    /// "- Title", as the source lists it. Holding it searches every source for that title; a tap folds the text like any other.
    @ViewBuilder
    private func titleLine(_ title: String) -> some View {
        let line = Text(verbatim: "- \(title)")
            .foregroundStyle(Theme.bodyText)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        if let searchTitle {
            Button(action: toggle) { line }
                .holdAction("Search all sources", style: DimOnPressStyle()) { searchTitle(title) }
                .accessibilityLabel(title)
        } else {
            line.accessibilityLabel(title)
        }
    }

    private var showAllTitles: some View {
        Button {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { allTitles = true }
        } label: {
            Text("Show all \(info.alternativeTitles.count) titles")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("show-all-titles")
    }

    /// The folded text at three lines and in full, hidden behind the real one, so the chevron shows only when there is more.
    private func measure(_ text: String) -> some View {
        ZStack(alignment: .top) {
            Text(text).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { foldedHeight = $0 }
            Text(text).fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
        }
        .font(.subheadline)
        .lineSpacing(1)
        .hidden()
        .accessibilityHidden(true)
    }

    /// Unfolds or folds at once, never animated. The page is a `List`, and a row changing height under an animation
    /// crossfades its old layout into its new one in place: the three folded lines and the row of chips sat over the
    /// unfolded text, and the chapter header over the titles, for the length of the animation.
    private func toggle() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { expanded.toggle() }
    }

    // MARK: Genres

    /// One row of chips that scrolls sideways, or every chip wrapped onto as many lines as it takes.
    private func genres(wrapped: Bool) -> some View {
        Group {
            if wrapped {
                ChipFlow(spacing: 8) { chips }
                    .padding(.horizontal, Theme.margin)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { chips }
                        .padding(.horizontal, Theme.margin)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chipsWidth = $0 }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Genres: " + info.genres.joined(separator: ", "))
    }

    private var chips: some View {
        ForEach(Array(info.genres.enumerated()), id: \.offset) { _, genre in
            if let searchGenre {
                // Only a hold does something; a tap on a chip is a tap on nothing.
                Button(action: {}) { GenreChip(name: genre) }
                    .holdAction("Search \(info.sourceName ?? "this source")", style: DimOnPressStyle()) { searchGenre(genre) }
                    .accessibilityLabel(genre)
            } else {
                GenreChip(name: genre)
            }
        }
    }
}

/// A genre, outlined: the series page's row of them reads as tags rather than buttons.
private struct GenreChip: View {
    let name: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Text(name)
            .font(.subheadline)
            .foregroundStyle(Theme.label)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .overlay { shape.strokeBorder(Theme.separator, lineWidth: 1) }
            .contentShape(shape)
    }
}
