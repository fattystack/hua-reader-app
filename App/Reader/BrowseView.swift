import ReaderCore
import SwiftData
import SwiftUI

struct BrowseView: View {
    @Environment(ImportController.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ServerRecord.createdAt) private var servers: [ServerRecord]
    @Environment(ProStore.self) private var pro
    @State private var showAddServer = false
    @State private var showPaywall = false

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
                    ForEach(servers) { server in
                        if let url = URL(string: server.urlString) {
                            if server.kind == .komga {
                                NavigationLink(value: KomgaServer(source: server.source, api: KomgaAPI(base: url), title: server.name)) {
                                    serverLabel(server, url)
                                }
                            } else {
                                NavigationLink(value: OPDSLocation(source: server.source, url: url, title: server.name)) {
                                    serverLabel(server, url)
                                }
                            }
                        }
                    }
                    .onDelete(perform: delete)
                    Button {
                        if ProAccess.canAddServer(currentCount: servers.count, isPro: pro.isPro) {
                            showAddServer = true
                        } else {
                            showPaywall = true
                        }
                    } label: {
                        Label("Add Server", systemImage: "plus")
                    }
                    comingSoon("Kavita", systemImage: "server.rack")
                } header: {
                    Text("Servers")
                } footer: {
                    Text("Reader only contacts the OPDS and Komga servers you add. Kavita isn’t available yet.")
                }
            }
            .navigationTitle("Browse")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: OPDSLocation.self) { OPDSFeedView(location: $0) }
            .navigationDestination(for: OPDSBook.self) { OPDSBookView(book: $0) }
            .komgaDestinations()
            .sheet(isPresented: $showAddServer) { AddServerView() }
            .sheet(isPresented: $showPaywall) { PaywallView() }
        }
    }

    private func serverLabel(_ server: ServerRecord, _ url: URL) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name)
                Text(url.host ?? server.urlString)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: server.kind == .komga ? "server.rack" : "books.vertical")
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            Keychain.setPassword("", for: servers[index].id)
            modelContext.delete(servers[index])
        }
        try? modelContext.save()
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
