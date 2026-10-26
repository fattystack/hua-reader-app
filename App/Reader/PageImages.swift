import Foundation
import ImageIO
import ReaderCore
import UIKit
import UniformTypeIdentifiers

struct LoadedImage: @unchecked Sendable {
    let image: UIImage
}

enum PageDecoder {
    nonisolated static func load(url: URL, maxPixel: CGFloat) -> LoadedImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return LoadedImage(image: UIImage(cgImage: image))
    }

    nonisolated static func pixelSize(at url: URL) -> PixelSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = intValue(properties[kCGImagePropertyPixelWidth]),
              let height = intValue(properties[kCGImagePropertyPixelHeight]),
              width > 0, height > 0
        else { return nil }
        return PixelSize(width: width, height: height)
    }

    /// Writes a JPEG cover next to the page. Returns the file name, or nil if decoding fails.
    nonisolated static func writeCover(from source: URL, to directory: URL) -> String? {
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 720,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else {
            return nil
        }
        let destinationURL = directory.appendingPathComponent("cover.jpg")
        guard let destination = CGImageDestinationCreateWithURL(destinationURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        let properties = [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary
        CGImageDestinationAddImage(destination, thumbnail, properties)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return "cover.jpg"
    }

    private nonisolated static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let number = value as? Int { return number }
        return nil
    }
}

final class PageImageCache: @unchecked Sendable {
    static let shared = PageImageCache()
    private let images = NSCache<NSString, UIImage>()

    init() {
        images.countLimit = 12
        images.totalCostLimit = 150_000_000
    }

    func image(for url: URL, maxPixel: CGFloat) -> UIImage? {
        images.object(forKey: key(url, maxPixel))
    }

    func store(_ image: UIImage, for url: URL, maxPixel: CGFloat) {
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        images.setObject(image, forKey: key(url, maxPixel), cost: cost)
    }

    func removeAll() {
        images.removeAllObjects()
    }

    /// Decodes off the main thread; ImageIO downsamples to `maxPixel`.
    func preload(_ urls: [URL], maxPixel: CGFloat) {
        let missing = urls.filter { image(for: $0, maxPixel: maxPixel) == nil }
        guard !missing.isEmpty else { return }
        Task.detached(priority: .utility) {
            for url in missing {
                guard let loaded = PageDecoder.load(url: url, maxPixel: maxPixel) else { continue }
                PageImageCache.shared.store(loaded.image, for: url, maxPixel: maxPixel)
            }
        }
    }

    private func key(_ url: URL, _ maxPixel: CGFloat) -> NSString {
        "\(url.path)|\(Int(maxPixel.rounded()))" as NSString
    }
}
