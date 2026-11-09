import ReaderCore
import SwiftUI

/// More > Labs. Switches for features that are built but not finished. Each is off until the reader turns it on.
struct LabsView: View {
    @AppStorage(CloudSync.enabledKey) private var iCloudSync = false

    var body: some View {
        ThemedList {
            Section {
                Toggle(CloudSync.isAvailable ? "iCloud sync" : "iCloud sync (Unavailable)", isOn: Binding(
                    get: { CloudSync.isAvailable && iCloudSync },
                    set: { iCloudSync = $0 }
                ))
                .disabled(!CloudSync.isAvailable)
                .accessibilityIdentifier("labs-icloud")
            } footer: {
                Text(iCloudFooter)
            }
            Section {
                Text("Labs features are early. They may change, and progress recorded in them may not carry over.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
            }
        }
        .navigationTitle("Labs")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var iCloudFooter: String {
        guard CloudSync.isAvailable else {
            // Builds without the iCloud entitlement (READER_ICLOUD, see docs/icloud-sync.md) can’t turn it on.
            return "iCloud sync isn’t available in this version of Reader. Your library and reading progress stay on this device."
        }
        if iCloudSync, let failure = CloudSync.startFailure {
            return "iCloud couldn’t start, so your library is on this device only for now. \(failure)"
        }
        return "Syncs your library, categories and reading progress across your devices. Comic files stay on each device, and a second device can show duplicates for now. Takes effect the next time you open Reader."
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
