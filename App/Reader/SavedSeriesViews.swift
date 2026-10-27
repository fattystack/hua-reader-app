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

    var body: some View {
        let server = servers.first { $0.id == series.serverID }
        let content = HStack(spacing: 12) {
            OPDSThumbnail(url: server?.resolved(series.thumbnailURL), source: server?.source ?? ServerSource(id: UUID(), username: ""))
                .frame(width: 48, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(series.title).font(.body.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                if let server { Text(server.name).font(.caption).foregroundStyle(Theme.indigo) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(series.title), \(subtitle)")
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
