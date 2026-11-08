import ReaderCore
import SwiftUI

/// More > Labs. Switches for features that are built but not finished. Each is off until the reader turns it on.
struct LabsView: View {
    @Environment(ProStore.self) private var pro
    @AppStorage(Labs.novelsKey) private var novels = false
    @AppStorage(CloudSync.enabledKey) private var iCloudSync = false
    @State private var showPaywall = false

    var body: some View {
        ThemedList {
            Section {
                Toggle("Light novels", isOn: $novels)
                    .accessibilityIdentifier("labs-novels")
            } footer: {
                Text("Import EPUB files from Files, iCloud Drive, Komga and Kavita, and read them in a text reader with themes, fonts and sizes. Splits the Library into Manga and Novels: tap the title at the top to switch. Extensions can also add novel source lists in the LNReader plugin format.")
            }
            Section {
                Toggle("iCloud sync (Pro)", isOn: Binding(
                    get: { CloudSync.isAvailable && iCloudSync },
                    set: { on in
                        if on && !pro.isPro { showPaywall = true } else { iCloudSync = on }
                    }
                ))
                .disabled(!CloudSync.isAvailable)
                .accessibilityIdentifier("labs-icloud")
            } footer: {
                Text(iCloudFooter)
            }
            Section {
                Text("Labs features are early. They may change, and progress recorded in them may not carry over.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Labs")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }

    private var iCloudFooter: String {
        guard CloudSync.isAvailable else {
            return "Syncs your library, categories and reading progress across your devices. This build isn’t signed for iCloud, so it can’t be turned on here. It needs a paid Apple Developer team: see docs/icloud-sync.md."
        }
        if iCloudSync, let failure = CloudSync.startFailure {
            return "iCloud couldn’t start, so your library is on this device only for now. \(failure)"
        }
        return "Syncs your library, categories and reading progress across your devices. Comic files stay on each device, and a second device can show duplicates for now. Takes effect the next time you open Mango Reader."
    }
}

/// Opens the reader that fits the file: the page reader for manga, the text reader for a novel.
struct LibraryReaderView: View {
    let comic: ComicRecord

    var body: some View {
        if comic.isNovel {
            NovelReaderView(comic: comic)
        } else {
            ReaderView(comic: comic)
        }
    }
}
