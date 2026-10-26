import SwiftUI
import UIKit

struct FileImage: View {
    let url: URL?
    var maxPixel: CGFloat = 800
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Rectangle()
                    .fill(Color.secondary.opacity(0.15))
            }
        }
        .task(id: "\(url?.path ?? "")|\(Int(maxPixel))") {
            guard let url else {
                image = nil
                return
            }
            if let cached = PageImageCache.shared.image(for: url, maxPixel: maxPixel) {
                image = cached
                return
            }
            let loaded = await Task.detached {
                PageDecoder.load(url: url, maxPixel: maxPixel)
            }.value
            guard !Task.isCancelled, let loaded else { return }
            PageImageCache.shared.store(loaded.image, for: url, maxPixel: maxPixel)
            image = loaded.image
        }
    }
}
