import ReaderCore
import SwiftUI

/// More > Labs. Switches for features that are built but not finished. Each is off until the reader turns it on.
struct LabsView: View {
    @AppStorage(Labs.novelsKey) private var novels = false

    var body: some View {
        ThemedList {
            Section {
                Toggle("Light novels", isOn: $novels)
                    .accessibilityIdentifier("labs-novels")
            } footer: {
                Text("Import EPUB files from Files, iCloud Drive, Komga and Kavita, and read them in a text reader with themes, fonts and sizes. Splits the Library into Manga and Novels: tap the title at the top to switch. Extensions can also add novel source lists in the LNReader plugin format.")
            }
            Section {
                Text("Labs features are early. They may change, and progress recorded in them may not carry over.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Labs")
        .navigationBarTitleDisplayMode(.inline)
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
