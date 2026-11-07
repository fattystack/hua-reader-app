import ReaderCore
import SwiftUI

/// Where a Library cover comes from. Shared by the grid, the list and the Continue card.
enum LibraryCover: Equatable {
    case file(UUID, String)
    case remote(URL?, ServerSource)
    case external(String, Int, String)
    /// A novel plugin's id and the cover link it gave.
    case novelPlugin(String, String?)
    case empty

    /// The cover for a saved series and/or a file on the device, by the Library grid's rules.
    /// Downloaded only never asks a server for a cover, and a missing server or extension falls back to the file.
    static func of(
        saved: SavedSeries?,
        file: ComicRecord?,
        downloadedOnly: Bool,
        servers: [ServerRecord],
        extensions: [InstalledExtensionRecord],
        novelPlugins: [InstalledNovelPluginRecord] = []
    ) -> LibraryCover {
        if downloadedOnly, let file { return .file(file.id, file.coverFileName) }
        if let saved {
            if let pluginID = NovelPlugins.pluginID(fromPackage: saved.externalPkg) {
                if novelPlugins.contains(where: { $0.pluginID == pluginID && $0.hasFile }) {
                    return .novelPlugin(pluginID, saved.thumbnailURL)
                }
            } else if let pkg = saved.externalPkg {
                let installed = extensions.contains { $0.pkg == pkg && $0.hasFile }
                if installed { return .external(pkg, saved.externalSource, saved.thumbnailURL ?? "") }
            } else if let server = servers.first(where: { $0.id == saved.serverID }) {
                return .remote(server.resolved(saved.thumbnailURL), server.source)
            }
        }
        if let file { return .file(file.id, file.coverFileName) }
        return .empty
    }
}

/// Draws a `LibraryCover` to fill its frame.
struct LibraryCoverView: View {
    let cover: LibraryCover
    var maxPixel: CGFloat = 480

    var body: some View {
        switch cover {
        case .file(let id, let file):
            FileImage(url: LibraryFiles.pageURL(id: id, file: file), maxPixel: maxPixel)
        case .remote(let url, let source):
            OPDSThumbnail(url: url, source: source, fills: true)
        case .external(let pkg, let source, let url):
            ExternalCover(pkg: pkg, source: source, url: url, fills: true, keep: true)
        case .novelPlugin(let pluginID, let url):
            NovelPluginCover(pluginID: pluginID, url: url, fills: true)
        case .empty:
            Rectangle().fill(.quaternary)
        }
    }
}

/// What the Continue reading card shows and does.
struct LibraryContinueTarget {
    var title: String
    /// "Chapter 112 · 8 pages left".
    var detail: String
    /// 0...1 for the thin bar; nil draws none.
    var fraction: Double?
    var cover: LibraryCover
    /// What the tap does, for VoiceOver: a comic opens the reader, a saved series its page.
    var hint: String
    var open: () -> Void
}

/// UX 16: the most recently read, unfinished series. One tap anywhere resumes it at the saved page.
/// The play button and progress bar take the cover's colour, as Continue does on the series page.
struct LibraryContinueCard: View {
    let target: LibraryContinueTarget
    /// The cover's colour, once the cover has drawn; nil keeps `Theme.accent` (also for a cover without colour).
    @State private var coverAccent: Color?

    private var accent: Color { coverAccent ?? Theme.accent }

    var body: some View {
        Button(action: target.open) {
            HStack(spacing: 14) {
                LibraryCoverView(cover: target.cover, maxPixel: 240)
                    .frame(width: 48, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.thumbRadius, style: .continuous))
                    // Set while the cover draws, so a cover already in memory colours the card on its first frame.
                    .onPreferenceChange(CoverImageKey.self) { coverAccent = SeriesAccent.color(for: $0?.image) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(target.title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                    if !target.detail.isEmpty {
                        Text(target.detail)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                    }
                    if let fraction = target.fraction {
                        Capsule()
                            .fill(Theme.raised)
                            .frame(height: 4)
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(accent)
                                    .scaleEffect(x: min(max(fraction, 0), 1), y: 1, anchor: .leading)
                            }
                            .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "play.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 44, height: 44)
                    .background(accent, in: Circle())
            }
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Resume \(target.title)")
        .accessibilityValue(target.detail)
        .accessibilityHint(target.hint)
        .accessibilityIdentifier("continue-card")
    }
}
