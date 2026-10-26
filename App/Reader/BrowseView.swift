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
                            IconTile(systemName: "folder", color: .blue)
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityLabel("Import from Files and iCloud Drive")
                } header: {
                    Text("On this device")
                }

                Section {
                    ForEach(servers) { server in
                        if let url = URL(string: server.urlString) {
                            if server.kind == .kavita {
                                if let key = Keychain.password(for: server.id) {
                                    NavigationLink(value: OPDSLocation(
                                        source: server.source, url: KavitaAPI(base: url).opds(apiKey: key), title: server.name
                                    )) {
                                        serverLabel(server, url)
                                    }
                                } else {
                                    // Still listed so it can be swiped away (it counts toward the free server limit).
                                    serverLabel(server, url, detail: "Key missing — delete and re-add")
                                }
                            } else if server.kind == .komga {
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
                } header: {
                    Text("Servers")
                } footer: {
                    Text("Reader only contacts the OPDS, Komga and Kavita servers you add.")
                }

                Section {
                    Button {
                        if ProAccess.canAddServer(currentCount: servers.count, isPro: pro.isPro) {
                            showAddServer = true
                        } else {
                            showPaywall = true
                        }
                    } label: {
                        Label("Add Server", systemImage: "plus")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .tint(Theme.indigo)
                }
            }
            .navigationTitle("Browse")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        Image(systemName: "arrow.down.circle")
                    }
                    .accessibilityLabel("Downloads")
                }
            }
            .navigationDestination(for: OPDSLocation.self) { OPDSFeedView(location: $0) }
            .navigationDestination(for: OPDSBook.self) { OPDSBookView(book: $0) }
            .komgaDestinations()
            #if DEBUG
            .onChange(of: servers.count, initial: true) { // `-UITestDropKavitaKey`: simulate a Keychain that lost the key.
                guard ProcessInfo.processInfo.arguments.contains("-UITestDropKavitaKey") else { return }
                for server in servers where server.kind == .kavita { Keychain.setPassword("", for: server.id) }
            }
            #endif
            .sheet(isPresented: $showAddServer) { AddServerView() }
            .sheet(isPresented: $showPaywall) { PaywallView() }
        }
    }

    private func serverLabel(_ server: ServerRecord, _ url: URL, detail: String? = nil) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name)
                Text(detail ?? url.host ?? server.urlString)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            IconTile(systemName: server.kind == .opds ? "dot.radiowaves.up.forward" : "server.rack",
                     color: server.kind == .opds ? .orange : server.kind == .komga ? .green : .blue)
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            Keychain.setPassword("", for: servers[index].id)
            modelContext.delete(servers[index])
        }
        try? modelContext.save()
    }
}
