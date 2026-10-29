import ReaderCore
import SwiftData
import SwiftUI

struct MoreView: View {
    @AppStorage(Privacy.downloadedOnlyKey) private var downloadedOnly = false
    @AppStorage(Privacy.incognitoKey) private var incognito = false
    @Query private var installedSources: [InstalledExtensionRecord]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: $downloadedOnly) {
                        Label { Text("Downloaded only") } icon: { IconTile(systemName: "arrow.down", color: Color(.darkGray)) }
                    }
                } footer: {
                    Text("Hides servers and skips update checks.")
                }
                Section {
                    Toggle(isOn: $incognito) {
                        Label { Text("Incognito mode") } icon: { IconTile(systemName: "eye.slash", color: Theme.indigo) }
                    }
                } footer: {
                    Text("Pauses reading history and progress.")
                }
                #if DEBUG
                if WebCheckFixture.enabled { WebCheckFixtureRow() }
                #endif
                Section {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Label { Text("Settings") } icon: { IconTile(systemName: "gearshape", color: .gray) }
                    }
                    NavigationLink {
                        TrackingView()
                    } label: {
                        Label { Text("Tracking") } icon: { IconTile(systemName: "chart.line.uptrend.xyaxis", color: .blue) }
                    }
                    NavigationLink {
                        ExternalSourcesView()
                    } label: {
                        Label { Text("External Sources") } icon: { IconTile(systemName: "globe", color: .orange) }
                    }
                    .badge(installedSources.filter(\.hasUpdate).count)
                    NavigationLink {
                        StatisticsView()
                    } label: {
                        Label { Text("Statistics") } icon: { IconTile(systemName: "chart.bar.fill", color: .green) }
                    }
                    NavigationLink {
                        AboutView()
                    } label: {
                        Label { Text("About") } icon: { IconTile(systemName: "info.circle", color: .teal) }
                    }
                    NavigationLink {
                        CreditsView()
                    } label: {
                        Label { Text("Credits") } icon: { IconTile(systemName: "heart.text.square", color: Theme.indigo) }
                    }
                }
            }
            .navigationTitle("More")
            .navigationBarTitleDisplayMode(.large)
        }
    }
}
