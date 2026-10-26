import SwiftUI

struct UpdatesView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label { Text("No updates") } icon: { Image(systemName: "bell").foregroundStyle(Theme.indigo) }
            } description: {
                Text("New chapters from your servers will appear here. Nothing is downloaded. This version only reads files already on this device.")
            }
            .navigationTitle("Updates")
            .navigationBarTitleDisplayMode(.large)
        }
    }
}
