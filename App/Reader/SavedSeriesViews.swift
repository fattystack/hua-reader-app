import ReaderCore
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

extension SavedSeries {
    /// The page this series opens on; nil once its server or extension is gone.
    func route(servers: [ServerRecord], extensions: [InstalledExtensionRecord]) -> (any Hashable)? {
        if let externalPkg {
            guard extensions.contains(where: { $0.pkg == externalPkg && $0.hasFile }), let externalRoute else { return nil }
            return externalRoute
        }
        guard let server = servers.first(where: { $0.id == serverID }), let url = URL(string: server.urlString) else { return nil }
        switch server.kind {
        case .komga:
            return KomgaBooksRoute(
                server: KomgaServer(source: server.source, api: KomgaAPI(base: url), title: server.name),
                series: KomgaSeries(id: seriesID, name: title, booksCount: chapterCount)
            )
        case .opds, .kavita:
            return server.resolved(seriesID).map { OPDSLocation(source: server.source, url: $0, title: title) }
        }
    }
}
