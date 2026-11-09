import ReaderCore
import SwiftUI
import UIKit

struct FileImage: View {
    let url: URL?
    var maxPixel: CGFloat = 800
    /// Where the image is drawn, in pixels. Overrides `maxPixel` so a page decodes at the size it is shown.
    var box: DecodeBox? = nil
    var contentMode: ContentMode = .fill
    /// Lets go of the decoded image when the view leaves the screen. For the webtoon strip: a lazy stack keeps the
    /// state of every row it has made, so a long chapter would otherwise hold each full-width page it scrolled past,
    /// outside the cache's limit. Back on screen it draws from the cache, or decodes again.
    var releasesOffscreen = false

    @State private var image: UIImage?

    private var decodeBox: DecodeBox { box ?? .square(Double(maxPixel)) }

    var body: some View {
        // A cached image draws on the first frame, so a cover scrolled back into a lazy grid doesn't flash its placeholder.
        let shown = image ?? url.flatMap { PageImageCache.shared.image(for: $0, box: decodeBox) }
        Group {
            if let image = shown {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: contentMode)
            } else {
                // Translucent, so the tile shows on the page, on cards and rows (both surface in Dark) and in the reader.
                Rectangle()
                    .fill(Theme.secondary.opacity(0.15))
            }
        }
        .publishesCover(shown)
        .onDisappear { if releasesOffscreen { image = nil } }
        .task(id: "\(url?.path ?? "")|\(decodeBox.key)") {
            guard let url else {
                image = nil
                return
            }
            let box = decodeBox
            if let cached = PageImageCache.shared.image(for: url, box: box) {
                image = cached
                return
            }
            let loaded = await PageImageCache.shared.decoded(url, box: box)
            guard !Task.isCancelled, let loaded else { return }
            image = loaded.image
        }
    }
}
