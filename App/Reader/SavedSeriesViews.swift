import ReaderCore
import SwiftData
import SwiftUI

extension ServerRecord {
    private static let keyToken = "{apikey}"

    /// Kavita puts its API key in every catalog address; keep it out of the (iCloud-synced) store.
    func stored(_ url: URL) -> String {
        guard kind == .kavita, let key = Keychain.password(for: id), !key.isEmpty else { return url.absoluteString }
        return url.absoluteString.replacingOccurrences(of: key, with: Self.keyToken)
    }

    func resolved(_ text: String?) -> URL? {
        guard var text else { return nil }
        if kind == .kavita, let key = Keychain.password(for: id) { text = text.replacingOccurrences(of: Self.keyToken, with: key) }
        return URL(string: text)
    }
}

/// A saved or streamed series that opens its page on the server it came from.
struct SavedSeriesRow: View {
    let series: SavedSeries
    let subtitle: String
    @Query private var servers: [ServerRecord]
    @Query private var extensions: [InstalledExtensionRecord]

    var body: some View {
        if let pkg = series.externalPkg { externalRow(pkg) } else { serverRow }
    }

    private func layout(_ thumbnail: some View, _ source: some View, label: String) -> some View {
        HStack(spacing: 12) {
            thumbnail
                .frame(width: 48, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(series.title).font(.body.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                source
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }

    /// A series from an installed extension; without its package it is listed but cannot open.
    @ViewBuilder
    private func externalRow(_ pkg: String) -> some View {
        let package = extensions.first { $0.pkg == pkg && $0.hasFile }
        let content = layout(
            Group {
                if package != nil {
                    ExternalCover(pkg: pkg, source: series.externalSource, url: series.thumbnailURL ?? "")
                } else {
                    Rectangle().fill(.quaternary).aspectRatio(2.0 / 3.0, contentMode: .fit)
                }
            },
            Group {
                if let package {
                    Text(package.name).font(.caption).foregroundStyle(Theme.tertiary)
                } else {
                    Label("Source not installed", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
                }
            },
            label: "\(series.title), \(subtitle), \(package?.name ?? "Source not installed")"
        )
        if package != nil, let route = series.externalRoute {
            NavigationLink(value: route) { content }
        } else {
            content.accessibilityHint("Install the source to open this series")
        }
    }

    @ViewBuilder
    private var serverRow: some View {
        let server = servers.first { $0.id == series.serverID }
        let content = layout(
            OPDSThumbnail(url: server?.resolved(series.thumbnailURL), source: server?.source ?? ServerSource(id: UUID(), username: "")),
            Group { if let server { Text(server.name).font(.caption).foregroundStyle(Theme.tertiary) } },
            label: "\(series.title), \(subtitle)"
        )
        if let server, let url = URL(string: server.urlString) {
            switch server.kind {
            case .komga:
                NavigationLink(value: KomgaBooksRoute(
                    server: KomgaServer(source: server.source, api: KomgaAPI(base: url), title: server.name),
                    series: KomgaSeries(id: series.seriesID, name: series.title, booksCount: series.chapterCount)
                )) { content }
            case .opds, .kavita:
                if let feed = server.resolved(series.seriesID) {
                    NavigationLink(value: OPDSLocation(source: server.source, url: feed, title: series.title)) { content }
                } else {
                    content
                }
            }
        } else {
            content
        }
    }
}
