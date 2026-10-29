import ReaderCore
import SwiftUI

/// One chapter row on the shared series page. The label and the download control stay with the source,
/// so a row keeps the wording and actions it already had.
struct SeriesChapterItem: Identifiable {
    var id: String
    var label: AnyView
    var trailing: AnyView
    var enabled: Bool = true
    var open: () -> Void
}

struct SeriesSortControl {
    var newestFirst: Bool
    var toggle: () -> Void
}

struct SeriesResumeControl {
    var title: String
    var accessibilityLabel: String
    var identifier: String?
    var busy: Bool = false
    var action: () -> Void
}

struct SeriesLibraryControl {
    var inLibrary: Bool
    var hint: String
    var haptics: Bool
    var action: () -> Void
    /// Nil when the source has no long-press. Otherwise the same add or remove as the tap.
    var longPress: (() -> Void)?
}

struct SeriesShareControl {
    var title: String
    var url: URL?
}

struct SeriesTrackingControl {
    var linked: Bool
    var action: () -> Void
}

/// The series page every source uses: cover and title, About, Add to Library, Continue/Start, and the chapter list.
/// The cover is one view, 112 by 168, clipped to `Theme.coverRadius`. It is the source of the reader zoom when the caller passes `zoom`.
struct SeriesDetailView: View {
    var title: String
    var author: String?
    var meta: String?
    var about: SeriesAboutInfo
    var chapters: [SeriesChapterItem]
    var heading: String
    var showsChapters: Bool
    var sort: SeriesSortControl?
    var resume: SeriesResumeControl?
    var library: SeriesLibraryControl?
    var share: SeriesShareControl?
    var tracking: SeriesTrackingControl?
    var isLoading: Bool
    var isEmpty: Bool
    var cover: AnyView
    var banner: AnyView = AnyView(EmptyView())
    var footer: AnyView = AnyView(EmptyView())
    /// The caller's namespace; its reader presentation adds `readerZoom(in:)` with the same one.
    var zoom: Namespace.ID?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header
                if hasActions { actionRow }
                SeriesAboutSection(info: about)
                banner
                if showsChapters { chapterSection }
                footer
            }
            .padding(.bottom, 24)
        }
        .background(alignment: .top) {
            LinearGradient(colors: [Color.accentColor.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 360).ignoresSafeArea()
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if isEmpty {
                ContentUnavailableView("Nothing Here", systemImage: "books.vertical")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let resume {
                resumeButton(resume)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// A single cover view. Do not wrap it: it is the zoom source, so it has to be the view that is 112 by 168.
    private var header: some View {
        HStack(alignment: .bottom, spacing: 16) {
            cover
                .frame(width: 112, height: 168)
                .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
                .readerZoomSource(in: zoom)
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                if let author, !author.isEmpty {
                    Text(author).font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let meta, !meta.isEmpty {
                    Text(meta).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var hasActions: Bool { library != nil || share != nil || tracking != nil }

    private var actionItems: [AnyView] {
        var items: [AnyView] = []
        if let library { items.append(AnyView(libraryButton(library))) }
        if let share { items.append(AnyView(shareButton(share))) }
        if let tracking { items.append(AnyView(trackingButton(tracking))) }
        return items
    }

    private var actionRow: some View {
        let items = actionItems
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 0) { ForEach(Array(items.enumerated()), id: \.offset) { $0.element } }
            } else {
                HStack(alignment: .top, spacing: 0) { ForEach(Array(items.enumerated()), id: \.offset) { $0.element } }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private func libraryButton(_ control: SeriesLibraryControl) -> some View {
        LibraryAddButton(control: control)
    }

    private func shareButton(_ share: SeriesShareControl) -> some View {
        Group {
            if let url = share.url {
                ShareLink(item: url, subject: Text(share.title)) { actionLabel("Share", "square.and.arrow.up") }
            } else {
                ShareLink(item: share.title) { actionLabel("Share", "square.and.arrow.up") }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Share \(share.title)")
    }

    private func trackingButton(_ control: SeriesTrackingControl) -> some View {
        Button(action: control.action) { actionLabel("Tracking", "chart.line.uptrend.xyaxis", highlighted: control.linked) }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Tracking")
    }

    private func actionLabel(_ title: String, _ symbol: String, highlighted: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.title3).frame(height: 28)
            Text(title).font(.caption.weight(.medium)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
        }
        .foregroundStyle(highlighted ? Color.accentColor : .secondary)
        .frame(maxWidth: .infinity, minHeight: 56)
        .contentShape(Rectangle())
    }

    private var chapterSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(heading).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if let sort {
                    Button(action: sort.toggle) {
                        Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Sort chapters")
                    .accessibilityValue(SeriesDetailCopy.sortValue(newestFirst: sort.newestFirst))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            ForEach(chapters) { chapter in
                HStack(spacing: 0) {
                    Button(action: chapter.open) { chapter.label }
                        .buttonStyle(.plain)
                        .disabled(!chapter.enabled)
                    chapter.trailing
                }
                Divider().padding(.leading, 16)
            }
        }
    }

    private func resumeButton(_ resume: SeriesResumeControl) -> some View {
        Button(action: resume.action) {
            HStack(spacing: 8) {
                if resume.busy {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "book.fill")
                }
                Text(resume.title).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
            }
            .font(.headline)
            .padding(.horizontal, 22)
            .frame(minHeight: 50)
            .foregroundStyle(.white)
            .background(Color.accentColor, in: Capsule())
            .shadow(color: Color.accentColor.opacity(resume.busy ? 0 : 0.4), radius: 12, y: 6)
            .opacity(resume.busy ? 0.55 : 1)
        }
        .disabled(resume.busy)
        .accessibilityLabel(resume.accessibilityLabel)
        .modifier(ResumeIdentifier(identifier: resume.identifier))
    }
}

/// Add to Library. The heart swaps with a symbol replace and bounces; both are skipped when Reduce Motion is on.
private struct LibraryAddButton: View {
    let control: SeriesLibraryControl
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @State private var taps = 0

    var body: some View {
        Button {
            if control.haptics { taps += 1 }
            control.action()
        } label: {
            VStack(spacing: 4) {
                LibraryHeartSymbol(filled: control.inLibrary, animate: !reduceMotion)
                    .font(.title3)
                    .frame(height: 28)
                Text(control.inLibrary ? "In Library" : "Add to Library")
                    .font(.caption.weight(.medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(control.inLibrary ? Color.accentColor : .secondary)
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel(control.inLibrary ? "In Library" : "Add to Library")
        .accessibilityHint(control.hint)
        .sensoryFeedback(.impact(weight: .light), trigger: taps) { _, _ in control.haptics && hapticsEnabled }
        .modifier(LibraryLongPress(control: control))
    }
}

/// The approved heart transition: `.contentTransition(.symbolEffect(.replace))` and a bounce when the filled state changes.
private struct LibraryHeartSymbol: View {
    let filled: Bool
    let animate: Bool

    var body: some View {
        let symbol = Image(systemName: filled ? "heart.fill" : "heart")
        if animate {
            symbol
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: filled)
        } else {
            symbol
        }
    }
}

private struct LibraryLongPress: ViewModifier {
    let control: SeriesLibraryControl

    func body(content: Content) -> some View {
        if let longPress = control.longPress {
            content.contextMenu {
                if control.inLibrary {
                    Button("Remove from Library", role: .destructive, action: longPress)
                } else {
                    Button("Add to Library", action: longPress)
                }
            }
        } else {
            content
        }
    }
}

private struct ResumeIdentifier: ViewModifier {
    let identifier: String?

    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

/// The reader opens as a zoom out of the series cover on iOS 18+. iOS 17 and Reduce Motion keep the full-screen slide-up.
/// Attach `readerZoomSource` to the cover and `readerZoom` to the view a `fullScreenCover` presents, with the same namespace.
extension View {
    @ViewBuilder func readerZoomSource(in namespace: Namespace.ID?) -> some View {
        if #available(iOS 18, *), let namespace {
            matchedTransitionSource(id: "series-cover", in: namespace) {
                $0.clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
            }
        } else {
            self
        }
    }

    func readerZoom(in namespace: Namespace.ID) -> some View { modifier(ReaderZoom(namespace: namespace)) }
}

private struct ReaderZoom: ViewModifier {
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18, *), !reduceMotion {
            content.navigationTransition(.zoom(sourceID: "series-cover", in: namespace))
        } else {
            content
        }
    }
}

/// The download control on a chapter row. Hidden when `offer` is `.hidden`.
struct SeriesDownloadButton: View {
    let title: String
    let offer: SeriesDownloadOffer
    var download: () -> Void
    var open: () -> Void
    var canOpen: Bool

    var body: some View {
        switch offer {
        case .hidden:
            EmptyView()
        case .ready:
            Button(action: download) {
                Image(systemName: "arrow.down.circle").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Download \(title)")
        case .busy:
            ProgressView().frame(width: 44, height: 44)
                .accessibilityLabel("Downloading \(title)")
        case .done:
            Button(action: open) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).frame(width: 44, height: 44)
            }
            .disabled(!canOpen)
            .accessibilityLabel("Downloaded \(title)")
            .accessibilityHint("Opens the downloaded copy")
        }
    }
}
