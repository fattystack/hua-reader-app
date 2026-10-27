import ReaderCore
import SwiftUI

struct MoreView: View {
    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Label { Text("Settings") } icon: { IconTile(systemName: "gearshape", color: .gray) }
                    }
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
