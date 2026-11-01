import ReaderCore
import SwiftData
import SwiftUI

/// Where a Browse row's "Source settings" leads.
enum SourceSettingsRoute: Hashable {
    case server(UUID)
    case external(String)
}

/// Browse > long-press > Source settings: the facts about one source, its pin, and the one destructive action.
/// Deleting a server or uninstalling an external source lives here now that rows no longer swipe.
struct SourceSettingsView: View {
    let route: SourceSettingsRoute
    @Binding var memory: BrowseSourceMemory
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var servers: [ServerRecord]
    @Query private var installed: [InstalledExtensionRecord]
    @State private var confirming = false

    private var server: ServerRecord? {
        guard case .server(let id) = route else { return nil }
        return servers.first { $0.id == id }
    }

    private var package: InstalledExtensionRecord? {
        guard case .external(let pkg) = route else { return nil }
        return installed.first { $0.pkg == pkg }
    }

    private var memoryID: String {
        switch route {
        case .server(let id): BrowseSourceMemory.serverID(id)
        case .external(let pkg): BrowseSourceMemory.externalID(pkg)
        }
    }

    private var title: String { server?.name ?? package?.name ?? "Source" }

    var body: some View {
        ThemedList {
            if let server {
                serverSection(server)
            } else if let package {
                packageSection(package)
            }
            Section {
                Toggle("Pinned", isOn: Binding(get: { memory.isPinned(memoryID) }, set: { _ in togglePin() }))
                    .accessibilityIdentifier("source-pinned")
            } footer: {
                Text("Pinned sources are listed first in Browse.")
            }
            if server != nil || package != nil {
                Section {
                    Button(server != nil ? "Delete server" : "Uninstall source", role: .destructive) { confirming = true }
                        .accessibilityIdentifier("source-remove")
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            server != nil ? "Delete this server?" : "Uninstall this source?", isPresented: $confirming, titleVisibility: .visible
        ) {
            Button(server != nil ? "Delete server" : "Uninstall", role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(server != nil ? "Its sign-in is removed from this device. Downloaded chapters stay in your library."
                : "Its package is removed from this device. Series it added to your library stay there.")
        }
    }

    private func serverSection(_ server: ServerRecord) -> some View {
        Section {
            LabeledContent("Name", value: server.name)
            LabeledContent("Type", value: server.kind.title)
            LabeledContent("Address", value: URL(string: server.urlString)?.host ?? server.urlString)
            if !server.username.isEmpty {
                LabeledContent("Username", value: server.username)
            }
        }
    }

    private func packageSection(_ package: InstalledExtensionRecord) -> some View {
        Section {
            LabeledContent("Name", value: package.name)
            LabeledContent("Language", value: BrowseLanguages.name(package.lang))
            if package.sourceCount > 1 {
                LabeledContent("Sources", value: "\(package.sourceCount)")
            }
            LabeledContent("Version", value: package.hasUpdate ? "\(package.versionName) · update to \(package.updateVersionName) in Extensions" : package.versionName)
            if let host = URL(string: package.repoURL)?.host {
                LabeledContent("Repository", value: host)
            }
        }
    }

    private func togglePin() {
        var next = memory
        next.togglePin(memoryID)
        next.save()
        memory = next
    }

    private func remove() {
        var next = memory
        next.remove(memoryID)
        next.save()
        memory = next
        if let server {
            Keychain.setPassword("", for: server.id)
            context.delete(server)
            try? context.save()
        } else if let package {
            ExternalSources.uninstall(package, in: context)
        }
        dismiss()
    }
}
