import SwiftUI

struct BrowseView: View {
    @Environment(ImportController.self) private var importer

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        importer.requestPicker()
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Files")
                                Text("Import CBZ, ZIP, or images from Files and iCloud Drive")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "folder")
                        }
                    }
                    .accessibilityLabel("Import from Files and iCloud Drive")
                } header: {
                    Text("On this device")
                }

                Section {
                    comingSoon("OPDS", systemImage: "books.vertical")
                    comingSoon("Komga", systemImage: "server.rack")
                    comingSoon("Kavita", systemImage: "server.rack")
                } header: {
                    Text("Servers")
                } footer: {
                    Text("These sources aren’t available yet. Reader does not use the network in this version.")
                }
            }
            .navigationTitle("Browse")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    private func comingSoon(_ title: String, systemImage: String) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            Text("Coming soon")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), coming soon")
    }
}
