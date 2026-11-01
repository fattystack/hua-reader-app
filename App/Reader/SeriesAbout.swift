import ReaderCore
import SwiftUI
import UIKit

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
    /// "Rank: #3" style numbers a source puts at the top of the description; shown under Details.
    var stats: [SeriesDescription.Stat] = []
    /// The series cover, drawn small on the About page.
    var cover: AnyView?

    func titles(languages: String, hideOriginal: Bool) -> (shown: [String], hidden: [String]) {
        TitlePreferences(stored: languages, hideOriginalLanguage: hideOriginal).split(alternativeTitles, sourceLanguage: sourceLanguage)
    }
}

/// Lays children out left to right and wraps to a new line when a row is full.
struct ChipFlow: Layout {
    var spacing: CGFloat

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
        return CGSize(width: proposal.width ?? 0, height: heights.reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX
            let height = row.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
            for view in row {
                let size = view.sizeThatFits(.unspecified)
                view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += height + spacing
        }
    }
}

private extension View {
    /// The rounded grey row the About section's links sit in; at least 44 pt tall.
    func card() -> some View {
        padding(.horizontal, 12).padding(.vertical, 10).frame(minHeight: 44)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
    }
}

private struct Chip: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 12)).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Theme.raised, in: Capsule())
    }
}

/// Summary, one grey line of genres and the "Also known as" strip; shows nothing for a series without metadata.
/// The links are buttons that call `openAbout`, not NavigationLinks: the section sits in one List row on the series page, and a
/// row with a link in it takes every tap, so "More" on the summary pushed About instead of expanding, and the row grew a chevron.
struct SeriesAboutSection: View {
    let info: SeriesAboutInfo
    /// Pushes the About page. The caller owns the destination, outside the lazy row.
    let openAbout: () -> Void
    @AppStorage(TitleLanguages.languagesKey) private var languages = ""
    @AppStorage(TitleLanguages.hideOriginalKey) private var hideOriginal = false
    @Environment(\.seriesAccent) private var accent

    var body: some View {
        let shown = info.titles(languages: languages, hideOriginal: hideOriginal).shown
        if !(info.summary.isEmpty && info.genres.isEmpty && info.alternativeTitles.isEmpty && info.stats.isEmpty) {
            VStack(alignment: .leading, spacing: 12) {
                if !info.summary.isEmpty { SummaryText(text: info.summary) }
                if !info.genres.isEmpty { genreLine }
                if !shown.isEmpty {
                    alsoKnownAs(shown)
                } else if info.genres.isEmpty {
                    // No strip and no genre line to open the About page from, so keep a row that does.
                    aboutLink
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 24)
        }
    }

    /// "Show all N titles" when there are titles to list, else "Details" (author, status, rank and the like).
    private var aboutLink: some View {
        let count = info.alternativeTitles.count
        return Button(action: openAbout) {
            HStack(spacing: 8) {
                Text(count > 0 ? "Show all \(count) titles" : "Details").font(.subheadline)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.chevron)
            }
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("about-link")
    }

    /// "Fantasy · Action · Drama · Seinen" on one grey line, cut with an ellipsis; opens the About page, which has them all.
    private var genreLine: some View {
        let genres = info.genres
        return Button(action: openAbout) {
            Text(genres.joined(separator: " · "))
                .font(Theme.caption)
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Genres: " + genres.joined(separator: ", "))
    }

    /// The first two titles in the reader's languages and "+N" for the rest of them; other languages are on the About page.
    private func alsoKnownAs(_ shown: [String]) -> some View {
        let first = Array(shown.prefix(2))
        let more = shown.count - first.count
        return Button(action: openAbout) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Also known as").font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Text(first.joined(separator: " · ")).lineLimit(1)
                        if more > 0 { Text("+\(more)").foregroundStyle(accent).layoutPriority(1) }
                    }
                    .font(.subheadline)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.chevron)
            }
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Also known as")
        .accessibilityValue(first.joined(separator: ", ") + (more > 0 ? ", and \(more) more" : ""))
    }
}

private struct Heights: Equatable {
    var clamped: CGFloat = 0
    var full: CGFloat = 0
}

private struct HeightsKey: PreferenceKey {
    static let defaultValue = Heights()
    static func reduce(value: inout Heights, nextValue: () -> Heights) {
        let next = nextValue()
        value = Heights(clamped: max(value.clamped, next.clamped), full: max(value.full, next.full))
    }
}

/// Three lines of the summary; the text or "More" expands it in place, and "Less" folds it back.
/// "More" appears only when the text is cut off.
private struct SummaryText: View {
    let text: String
    @State private var expanded = false
    @State private var heights = Heights()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.seriesAccent) private var accent

    private var canToggle: Bool { expanded || heights.full > heights.clamped + 1 }

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(text).lineLimit(expanded ? nil : 3).frame(maxWidth: .infinity, alignment: .leading)
                .font(.subheadline)
                .lineSpacing(1)
                .foregroundStyle(Theme.bodyText)
                .contentShape(Rectangle())
                .onTapGesture { if canToggle { toggle() } }
                // The same text clamped and unclamped, only measured, so the answer does not change while expanded.
                .background(alignment: .top) {
                    ZStack {
                        Text(text).lineLimit(3).fixedSize(horizontal: false, vertical: true).hidden()
                            .background(GeometryReader { Color.clear.preference(key: HeightsKey.self, value: Heights(clamped: $0.size.height)) })
                        Text(text).fixedSize(horizontal: false, vertical: true).hidden()
                            .background(GeometryReader { Color.clear.preference(key: HeightsKey.self, value: Heights(full: $0.size.height)) })
                    }
                    .font(.subheadline)
                    .lineSpacing(1)
                }
                .onPreferenceChange(HeightsKey.self) { heights = $0 }
            if canToggle {
                Button(expanded ? "Less" : "More", action: toggle)
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("summary-more")
            }
        }
    }

    private func toggle() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { expanded.toggle() }
    }
}

/// The pushed "About" page.
struct SeriesAboutView: View {
    let info: SeriesAboutInfo
    @AppStorage(TitleLanguages.languagesKey) private var languages = ""
    @AppStorage(TitleLanguages.hideOriginalKey) private var hideOriginal = false

    var body: some View {
        let shown = info.titles(languages: languages, hideOriginal: hideOriginal).shown
        let details = [("Author", info.author), ("Artist", info.artist), ("Status", info.status), ("Source", info.sourceName)]
            .compactMap { label, value in value.flatMap { $0.isEmpty ? nil : (label, $0) } } + info.stats.map { ($0.label, $0.value) }
        List {
            Section {
                HStack(spacing: 16) {
                    if let cover = info.cover {
                        cover.frame(width: 64, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.title).font(.headline)
                        let line = [info.author, info.status].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                        if !line.isEmpty { Text(line).font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
                .listRowBackground(Color.clear)
            }
            if !details.isEmpty {
                Section("Details") {
                    ForEach(Array(details.enumerated()), id: \.offset) { _, detail in
                        LabeledContent(detail.0, value: detail.1)
                    }
                }
                .listRowBackground(Theme.groupedRow)
            }
            if !info.genres.isEmpty {
                Section("Genres") {
                    ChipFlow(spacing: 8) { ForEach(info.genres, id: \.self) { Chip(text: $0) } }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Genres: " + info.genres.joined(separator: ", "))
                }
                .listRowBackground(Theme.groupedRow)
            }
            if !info.alternativeTitles.isEmpty {
                Section("Also known as") {
                    ForEach(shown, id: \.self) { TitleRow(title: $0, showLanguage: true) }
                    NavigationLink("Show all \(info.alternativeTitles.count) titles") { AllTitlesView(info: info) }
                }
                .listRowBackground(Theme.groupedRow)
            }
        }
        .themedList()
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A title with its language and a button that copies it.
private struct TitleRow: View {
    let title: String
    let showLanguage: Bool

    var body: some View {
        HStack {
            Text(title).textSelection(.enabled)
            Spacer(minLength: 8)
            if showLanguage {
                Text(TitleLanguages.name(TitleLanguage.tag(title))).font(.subheadline).foregroundStyle(.secondary)
            }
            Button {
                UIPasteboard.general.string = title
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Image(systemName: "doc.on.doc").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Copy \(title)")
        }
    }
}

/// Every alternative title by language, or only the reader's languages.
struct AllTitlesView: View {
    let info: SeriesAboutInfo
    @AppStorage(TitleLanguages.languagesKey) private var languages = ""
    @AppStorage(TitleLanguages.hideOriginalKey) private var hideOriginal = false
    @State private var all = false

    var body: some View {
        let titles = all ? info.alternativeTitles : info.titles(languages: languages, hideOriginal: hideOriginal).shown
        let groups = Dictionary(grouping: titles, by: TitleLanguage.tag)
        let order = titles.map(TitleLanguage.tag).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        List {
            Section {
                Picker("Show", selection: $all) {
                    Text("My languages").tag(false)
                    Text("All \(info.alternativeTitles.count)").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            ForEach(order, id: \.self) { tag in
                Section(TitleLanguages.name(tag)) {
                    ForEach(groups[tag] ?? [], id: \.self) { TitleRow(title: $0, showLanguage: false) }
                }
                .listRowBackground(Theme.groupedRow)
            }
        }
        .themedList()
        .navigationTitle("All titles")
        .navigationBarTitleDisplayMode(.inline)
    }
}
