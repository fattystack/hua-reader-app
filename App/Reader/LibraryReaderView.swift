import ReaderCore
import SwiftUI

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
