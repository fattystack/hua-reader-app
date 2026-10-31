import ReaderCore
import SwiftUI
import UIKit

struct FileImage: View {
    let url: URL?
    var maxPixel: CGFloat = 800
    /// Where the image is drawn, in pixels. Overrides `maxPixel` so a page decodes at the size it is shown.
    var box: DecodeBox? = nil
    var contentMode: ContentMode = .fill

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
                Rectangle()
                    .fill(Color.secondary.opacity(0.15))
            }
        }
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
            let loaded = await Task.detached {
                PageDecoder.load(url: url, box: box)
            }.value
            guard !Task.isCancelled, let loaded else { return }
            PageImageCache.shared.store(loaded.image, for: url, box: box)
            image = loaded.image
        }
    }
}
