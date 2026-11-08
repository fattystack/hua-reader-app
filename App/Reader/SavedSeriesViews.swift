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

    /// The saved address with the Kavita key put back. Only into an address on this server: a saved link can come from a
    /// backup, so one pointing anywhere else gets no key (and no link), like `shouldSendCredentials` everywhere else.
    func resolved(_ text: String?) -> URL? {
        guard let text else { return nil }
        guard kind == .kavita, text.contains(Self.keyToken), let key = Keychain.password(for: id) else { return URL(string: text) }
        guard let url = URL(string: text.replacingOccurrences(of: Self.keyToken, with: key)), let server = URL(string: urlString),
              shouldSendCredentials(server: server, to: url) else { return nil }
        return url
    }
}

/// Wraps a label in the link that opens a saved or streamed series on its server or source.
/// A series whose server is gone, or whose source is not installed, keeps the label without a link.
struct SavedSeriesLink<Label: View>: View {
    let series: SavedSeries
    @ViewBuilder let label: () -> Label
    @Query private var servers: [ServerRecord]
    @Query private var extensions: [InstalledExtensionRecord]
    @Query private var novelPlugins: [InstalledNovelPluginRecord]

    var body: some View {
        if let pluginID = NovelPlugins.pluginID(fromPackage: series.externalPkg) {
            if novelPlugins.contains(where: { $0.pluginID == pluginID && $0.hasFile }), let route = series.novelPluginRoute {
                NavigationLink(value: route, label: label)
            } else {
                label().accessibilityHint("Install the source to open this series")
            }
        } else if let pkg = series.externalPkg {
            let installed = extensions.contains { $0.pkg == pkg && $0.hasFile }
            if installed, let route = series.externalRoute {
                NavigationLink(value: route, label: label)
            } else {
                label().accessibilityHint("Install the source to open this series")
            }
        } else if let server = servers.first(where: { $0.id == series.serverID }), let url = URL(string: server.urlString) {
            switch server.kind {
            case .komga:
                NavigationLink(value: KomgaBooksRoute(
                    server: KomgaServer(source: server.source, api: KomgaAPI(base: url), title: server.name),
                    series: KomgaSeries(id: series.seriesID, name: series.title, booksCount: series.chapterCount)
                ), label: label)
            case .opds, .kavita:
                if let feed = server.resolved(series.seriesID) {
                    NavigationLink(value: OPDSLocation(source: server.source, url: feed, title: series.title), label: label)
                } else {
                    label()
                }
            }
        } else {
            label()
        }
    }
}

/// A saved or streamed series that opens its page on the server it came from.
struct SavedSeriesRow: View {
    let series: SavedSeries
    let subtitle: String
    @Query private var servers: [ServerRecord]
    @Query private var extensions: [InstalledExtensionRecord]
    @Query private var novelPlugins: [InstalledNovelPluginRecord]

    var body: some View {
        SavedSeriesLink(series: series) {
            if let pluginID = NovelPlugins.pluginID(fromPackage: series.externalPkg) {
                novelPluginRow(pluginID)
            } else if let pkg = series.externalPkg {
                externalRow(pkg)
            } else {
                serverRow
            }
        }
    }

    /// A novel from a plugin; without the plugin it is listed but cannot open.
    private func novelPluginRow(_ pluginID: String) -> some View {
        let plugin = novelPlugins.first { $0.pluginID == pluginID && $0.hasFile }
        return layout(
            Group {
                if plugin != nil {
                    NovelPluginCover(pluginID: pluginID, url: series.thumbnailURL, radius: Theme.thumbRadius)
                } else {
                    Rectangle().fill(.quaternary).aspectRatio(2.0 / 3.0, contentMode: .fit)
                }
            },
            Group {
                if let plugin {
                    Text(plugin.name).font(.caption).foregroundStyle(Theme.tertiary)
                } else {
                    Label("Source not installed", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.secondary)
                }
            },
            label: "\(series.title), \(subtitle), \(plugin?.name ?? "Source not installed")"
        )
    }

    private func layout(_ thumbnail: some View, _ source: some View, label: String) -> some View {
        HStack(spacing: 12) {
            thumbnail
                .frame(width: 48, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: Theme.thumbRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(series.title).font(.body.weight(.semibold)).foregroundStyle(Theme.label).lineLimit(2)
                Text(subtitle).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(2)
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
    private func externalRow(_ pkg: String) -> some View {
        let package = extensions.first { $0.pkg == pkg && $0.hasFile }
        return layout(
            Group {
                if package != nil {
                    ExternalCover(pkg: pkg, source: series.externalSource, url: series.thumbnailURL ?? "", radius: Theme.thumbRadius, keep: true)
                } else {
                    Rectangle().fill(.quaternary).aspectRatio(2.0 / 3.0, contentMode: .fit)
                }
            },
            Group {
                if let package {
                    Text(package.name).font(.caption).foregroundStyle(Theme.tertiary)
                } else {
                    Label("Source not installed", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.secondary)
                }
            },
            label: "\(series.title), \(subtitle), \(package?.name ?? "Source not installed")"
        )
    }

    private var serverRow: some View {
        let server = servers.first { $0.id == series.serverID }
        return layout(
            OPDSThumbnail(url: server?.resolved(series.thumbnailURL), source: server?.source ?? ServerSource(id: UUID(), username: "")),
            Group { if let server { Text(server.name).font(.caption).foregroundStyle(Theme.tertiary) } },
            label: "\(series.title), \(subtitle)"
        )
    }
}

/// The cover of a saved series, for rows that draw their own layout.
struct SavedSeriesCover: View {
    let series: SavedSeries
    @Query private var servers: [ServerRecord]
    @Query private var extensions: [InstalledExtensionRecord]
    @Query private var novelPlugins: [InstalledNovelPluginRecord]

    var body: some View {
        if let pluginID = NovelPlugins.pluginID(fromPackage: series.externalPkg) {
            if novelPlugins.contains(where: { $0.pluginID == pluginID && $0.hasFile }) {
                NovelPluginCover(pluginID: pluginID, url: series.thumbnailURL, fills: true)
            } else {
                Rectangle().fill(.quaternary)
            }
        } else if let pkg = series.externalPkg {
            if extensions.contains(where: { $0.pkg == pkg && $0.hasFile }) {
                ExternalCover(pkg: pkg, source: series.externalSource, url: series.thumbnailURL ?? "", fills: true, keep: true)
            } else {
                Rectangle().fill(.quaternary)
            }
        } else {
            let server = servers.first { $0.id == series.serverID }
            OPDSThumbnail(
                url: server?.resolved(series.thumbnailURL), source: server?.source ?? ServerSource(id: UUID(), username: ""), fills: true
            )
        }
    }
}
