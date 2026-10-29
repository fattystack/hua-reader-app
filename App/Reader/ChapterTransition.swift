import ReaderCore
import SwiftUI

enum ChapterEdge: Equatable {
    case previous, next
}

enum ChapterMotion: Equatable {
    case forward, backward
}

/// What the transition card needs to draw one neighboring chapter.
struct ChapterNeighborInfo: Equatable {
    var title: String
    /// "Riptide" from "Ch. 13 · Riptide". Nil when the title has no separate name.
    var name: String?
    var pageCount: Int
    var dateText: String?
    var downloaded: Bool
    var coverURL: URL?
}

struct ChapterTransitionModel: Equatable {
    var finishedTitle: String = ""
    /// The source marks a finished chapter read. Shown even in Incognito, where only the sync line below is hidden.
    var markedRead: Bool = false
    /// A finished chapter is also sent to tracking, which Incognito never does.
    var synced: Bool = false
    var next: ChapterNeighborInfo?
    var previous: ChapterNeighborInfo?
    /// "Ch 13" for the pull ring. Empty when there is no next chapter.
    var pull: String = ""
    /// "Ch. 13" for the vertical hint. Empty when there is no next chapter.
    var nextLabel: String = ""

    static let empty = ChapterTransitionModel()
}

/// One chapter the reader can open, already paired with the fields the card shows.
struct ReaderChapterLink: Identifiable, Equatable {
    var id: String
    var title: String
    var pageCount: Int
    var dateText: String?
    var downloaded: Bool
    var coverURL: URL?
}

/// Oldest-first chapters with an id index, built once per series rather than on every page turn.
struct ChapterLinkSequence: Equatable {
    var ordered: [ReaderChapterLink]
    private var index: [String: Int]

    init(_ links: [ReaderChapterLink]) {
        var byID: [String: ReaderChapterLink] = [:]
        byID.reserveCapacity(links.count)
        for link in links where byID[link.id] == nil { byID[link.id] = link }
        var seen = Set<String>()
        ordered = ChapterNavigation.readingOrder(links.map { ReaderChapter(id: $0.id, title: $0.title) }).compactMap { ref in
            guard seen.insert(ref.id).inserted else { return nil }
            return byID[ref.id]
        }
        index = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($1.id, $0) })
    }

    func previous(of id: String) -> ReaderChapterLink? {
        guard let place = index[id], place > 0 else { return nil }
        return ordered[place - 1]
    }

    func next(of id: String) -> ReaderChapterLink? {
        guard let place = index[id], place + 1 < ordered.count else { return nil }
        return ordered[place + 1]
    }
}

/// Holds one sequence until the chapter list itself changes.
@MainActor
final class ChapterLinkCache {
    private var signature: [String] = []
    private var stored = ChapterLinkSequence([])

    func sequence(for links: [ReaderChapterLink]) -> ChapterLinkSequence {
        let next = links.map {
            "\($0.id)\u{1}\($0.title)\u{1}\($0.pageCount)\u{1}\($0.downloaded)\u{1}\($0.dateText ?? "")\u{1}\($0.coverURL?.absoluteString ?? "")"
        }
        if next != signature {
            signature = next
            stored = ChapterLinkSequence(links)
        }
        return stored
    }
}

enum ChapterCatalog {
    static func model(currentTitle: String, sequence: ChapterLinkSequence, currentID: String, tracked: Bool) -> ChapterTransitionModel {
        let next = sequence.next(of: currentID)
        let previous = sequence.previous(of: currentID)
        return ChapterTransitionModel(
            finishedTitle: ChapterNavigation.displayTitle(currentTitle),
            markedRead: tracked,
            synced: tracked && Privacy.recordsProgress,
            next: next.map(info),
            previous: previous.map(info),
            pull: next.map { ChapterNavigation.pullLabel($0.title) } ?? "",
            nextLabel: next.map { ChapterNavigation.barLabel($0.title) } ?? ""
        )
    }

    static func subtitle(currentTitle: String, sequence: ChapterLinkSequence, currentID: String, edge: ChapterEdge?) -> String? {
        let current = ChapterNavigation.barLabel(currentTitle)
        switch edge {
        case .next:
            if let next = sequence.next(of: currentID) {
                return "\(current) → \(ChapterNavigation.barLabel(next.title))"
            }
            return "\(current) · caught up"
        case .previous:
            if let previous = sequence.previous(of: currentID) {
                return "\(ChapterNavigation.barLabel(previous.title)) → \(current)"
            }
            return current
        case nil:
            return nil
        }
    }

    static func info(_ link: ReaderChapterLink) -> ChapterNeighborInfo {
        ChapterNeighborInfo(
            title: ChapterNavigation.displayTitle(link.title),
            name: ChapterNavigation.chapterName(link.title),
            pageCount: link.pageCount,
            dateText: link.dateText,
            downloaded: link.downloaded,
            coverURL: link.coverURL
        )
    }

    /// Tachiyomi stores milliseconds. A small value is seconds.
    static func uploaded(_ value: Int64) -> String? {
        guard value > 0 else { return nil }
        let seconds = value > 10_000_000_000 ? TimeInterval(value) / 1000 : TimeInterval(value)
        return Date(timeIntervalSince1970: seconds).formatted(.dateTime.month(.abbreviated).day())
    }
}

/// Slides the incoming chapter. Reduce Motion fades it in and does not move it.
struct ChapterArrival: ViewModifier {
    var presented: Bool
    var motion: ChapterMotion
    var vertical: Bool
    var rtl: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        GeometryReader { geo in
            content
                .frame(width: geo.size.width, height: geo.size.height)
                .offset(offset(in: geo.size))
                .opacity(!presented && reduceMotion ? 0 : 1)
        }
        .ignoresSafeArea()
    }

    private func offset(in size: CGSize) -> CGSize {
        guard !presented, !reduceMotion else { return .zero }
        if vertical {
            return CGSize(width: 0, height: motion == .backward ? -size.height : size.height)
        }
        let fromTrailing = motion == .forward ? !rtl : rtl
        return CGSize(width: fromTrailing ? size.width : -size.width, height: 0)
    }
}

extension View {
    func chapterArrival(presented: Bool, motion: ChapterMotion, vertical: Bool, rtl: Bool) -> some View {
        modifier(ChapterArrival(presented: presented, motion: motion, vertical: vertical, rtl: rtl))
    }
}

enum ChapterMotionStyle {
    static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.25) : .spring(duration: 0.4, bounce: 0)
    }
}

private enum ChapterPalette {
    static let label2 = Color(red: 235 / 255, green: 235 / 255, blue: 245 / 255).opacity(0.6)
    static let label3 = Color(red: 235 / 255, green: 235 / 255, blue: 245 / 255).opacity(0.3)
    static let ok = Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)
    static let warn = Color(red: 255 / 255, green: 159 / 255, blue: 10 / 255)
    /// Theme.indigo in dark mode. The card sits on black, so it does not follow a light appearance.
    static let ring = Color(red: 0.490, green: 0.478, blue: 1)
}

/// Glass: r26 with a black 60% edge, the drop shadow and the two inner highlights. Classic: flat #161618 at 95%, r12.
private struct ChapterCardSurface: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *), ReaderGlass.isOn {
            let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
            content
                .glassEffect(.regular, in: shape)
                .overlay { shape.strokeBorder(.black.opacity(0.6), lineWidth: 1) }
                .overlay {
                    shape.inset(by: 1).strokeBorder(.white.opacity(0.07), lineWidth: 1)
                }
                .overlay {
                    shape.inset(by: 1).strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.28), .clear], startPoint: .top, endPoint: .center),
                        lineWidth: 1
                    )
                }
                .shadow(color: .black.opacity(0.4), radius: 14, y: 10)
        } else {
            content.background(ReaderGlass.classicFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

/// The A1 cards. The paged reader centers them on a black page; vertical stacks them in the footer.
struct ChapterTransitionCards: View {
    var edge: ChapterEdge
    var model: ChapterTransitionModel
    var hint: String?

    var body: some View {
        VStack(spacing: 14) {
            if edge == .next {
                finishedCard
                if let next = model.next {
                    neighborCard(kicker: "Next", info: next, titleSize: 18)
                } else {
                    caughtUpCard
                }
            } else if let previous = model.previous {
                neighborCard(kicker: "Previous", info: previous, titleSize: 18)
            }
            if let hint {
                Text(hint)
                    .font(.system(size: 13))
                    .foregroundStyle(ChapterPalette.label3)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
            }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }

    private var finishedCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            kicker("Finished")
            Text(model.finishedTitle)
                .font(.system(size: 20, weight: .bold))
                .tracking(-0.2)
                .foregroundStyle(.white)
                .padding(.top, 4)
            if model.markedRead {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                    Text(model.synced ? "Marked as read · synced to tracking" : "Marked as read")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(ChapterPalette.ok)
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .modifier(ChapterCardSurface())
    }

    private var caughtUpCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            kicker("Next")
            Text("No next chapter")
                .font(.system(size: 20, weight: .bold))
                .tracking(-0.2)
                .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .modifier(ChapterCardSurface())
    }

    private func neighborCard(kicker label: String, info: ChapterNeighborInfo, titleSize: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 14) {
            ChapterThumb(title: info.title, url: info.coverURL)
            VStack(alignment: .leading, spacing: 0) {
                kicker(label)
                Text(info.title)
                    .font(.system(size: titleSize, weight: .bold))
                    .tracking(-0.2)
                    .foregroundStyle(.white)
                    .padding(.top, 4)
                meta(info)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .modifier(ChapterCardSurface())
    }

    private func kicker(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .tracking(0.4)
            .textCase(.uppercase)
            .foregroundStyle(ChapterPalette.label2)
    }

    @ViewBuilder
    private func meta(_ info: ChapterNeighborInfo) -> some View {
        let line = metaLine(info)
        VStack(alignment: .leading, spacing: 6) {
            if !line.isEmpty {
                Text(line)
                    .font(.system(size: 13))
                    .foregroundStyle(ChapterPalette.label2)
            }
            downloadTag(info.downloaded)
        }
        .padding(.top, 6)
    }

    private func metaLine(_ info: ChapterNeighborInfo) -> String {
        var parts: [String] = []
        if info.pageCount > 0 {
            parts.append("\(info.pageCount) \(info.pageCount == 1 ? "page" : "pages")")
        }
        if let date = info.dateText, !date.isEmpty { parts.append(date) }
        return parts.joined(separator: " · ")
    }

    fileprivate func downloadTag(_ downloaded: Bool) -> some View {
        Text(downloaded ? "Downloaded" : "Not downloaded · streams")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(ChapterPalette.warn)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(ChapterPalette.warn.opacity(0.18), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct ChapterThumb: View {
    var title: String
    var url: URL?

    var body: some View {
        FileImage(url: url, maxPixel: 200, contentMode: .fill)
            .frame(width: 44, height: 62)
            .background(gradient)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .accessibilityHidden(true)
    }

    private var gradient: LinearGradient {
        let hue = Double(title.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 360) / 360
        return LinearGradient(
            colors: [
                Color(hue: hue, saturation: 0.45, brightness: 0.58),
                Color(hue: (hue + 30 / 360).truncatingRemainder(dividingBy: 1), saturation: 0.40, brightness: 0.28),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

/// Full-screen paged slot. The same cards as the vertical footer, centered, with the swipe hint.
struct ChapterTransitionPage: View {
    var edge: ChapterEdge
    var model: ChapterTransitionModel

    var body: some View {
        ZStack {
            ChapterTransitionCards(
                edge: edge,
                model: model,
                hint: edge == .previous ? "Swipe or tap ‹ to continue" : "Swipe or tap › to continue"
            )
            .padding(.horizontal, 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
    }
}

/// A1 cards at the bottom of a webtoon, plus the A2 pull ring.
struct VerticalChapterEnd: View {
    var model: ChapterTransitionModel
    var progress: CGFloat
    var armed: Bool
    /// Latched when the pull arms and cleared when the finger lifts, so the arrow stays big if the pull eases back.
    var held: Bool
    var popToken: Int
    var reduceMotion: Bool

    /// The pull gesture is `onScrollPhaseChange`, which is iOS 18. Below that the ring would fill and never advance.
    private var canPull: Bool {
        if #available(iOS 18, *) { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 28) {
            ChapterTransitionCards(
                edge: .next,
                model: model,
                hint: model.next != nil && canPull ? "Keep scrolling to start \(model.nextLabel)" : nil
            )
            if let next = model.next, canPull {
                VStack(spacing: 12) {
                    ring
                    Text("End of \(model.finishedTitle)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    VStack(spacing: 0) {
                        pullLabel
                        Text(ringSubtitle(next))
                            .font(.system(size: 13))
                            .foregroundStyle(ChapterPalette.label2)
                            .multilineTextAlignment(.center)
                    }
                }
            }
        }
        .padding(.top, 28)
        .padding(.horizontal, 22)
        // Clears the page pill and home indicator at rest, so the pull label is not under them.
        .padding(.bottom, 96)
        .frame(maxWidth: .infinity, minHeight: 360, alignment: .top)
        .background(.black)
        .environment(\.colorScheme, .dark)
    }

    /// Two layers. The strokes pop once when the pull arms, then settle at 1. The arrow is separate:
    /// once armed it scales to 1.3× and stays there until the finger lifts or the pull is gone (chapter.html L371).
    private var ring: some View {
        ZStack {
            ringMark
                .keyframeAnimator(initialValue: 1.0, trigger: popToken) { view, scale in
                    view.scaleEffect(scale)
                } keyframes: { _ in
                    SpringKeyframe(reduceMotion ? 1.0 : 1.1, duration: 0.1, spring: .init(duration: 0.25, bounce: 0.3))
                    SpringKeyframe(1.0, spring: .init(duration: 0.25, bounce: 0.3))
                }
            Text("↓")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(.white)
                .scaleEffect(reduceMotion || !held ? 1 : 1.3)
                .animation(nil, value: held)
        }
        .frame(width: 52, height: 52)
        .accessibilityHidden(true)
    }

    private var ringMark: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.15), lineWidth: 4)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(ChapterPalette.ring, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(nil, value: progress)
        }
        .frame(width: 44, height: 44)
        .frame(width: 52, height: 52)
    }

    private var pullLabel: some View {
        let name = model.pull.isEmpty ? "the next chapter" : model.pull
        return ZStack {
            Text("Pull for \(name)").opacity(armed ? 0 : 1)
            Text("Release for \(name)").opacity(armed ? 1 : 0)
        }
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(.white)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : nil, value: armed)
        .accessibilityLabel(armed ? "Release for \(name)" : "Pull for \(name)")
    }

    private func ringSubtitle(_ info: ChapterNeighborInfo) -> String {
        var parts: [String] = []
        if let name = info.name { parts.append(name) }
        if info.pageCount > 0 {
            parts.append("\(info.pageCount) \(info.pageCount == 1 ? "page" : "pages")")
        }
        parts.append(info.downloaded ? "Downloaded" : "Not downloaded, streams")
        return parts.joined(separator: " · ")
    }
}

/// ‹ › beside the reader title. Disabled (and dimmed) when that direction has no chapter.
struct ChapterChevronButton: View {
    var forward: Bool
    var enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: forward ? "chevron.right" : "chevron.left")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .topBarGlass(Circle())
        .opacity(enabled ? 1 : 0.3)
        .disabled(!enabled)
        .accessibilityLabel(forward ? "Next chapter" : "Previous chapter")
    }
}
