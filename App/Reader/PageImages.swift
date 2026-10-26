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

@MainActor
final class PageImageCache {
    static let shared = PageImageCache()
    private var images: [String: UIImage] = [:]
    private let limit = 24

    func image(for url: URL, maxPixel: CGFloat) -> UIImage? {
        images[key(url, maxPixel)]
    }

    func store(_ image: UIImage, for url: URL, maxPixel: CGFloat) {
        if images.count >= limit { images.removeAll() }
        images[key(url, maxPixel)] = image
    }

    func removeAll() {
        images.removeAll()
    }

    func preload(_ urls: [URL], maxPixel: CGFloat) {
        let missing = urls.filter { images[key($0, maxPixel)] == nil }
        guard !missing.isEmpty else { return }
        Task.detached {
            for url in missing {
                guard let loaded = PageDecoder.load(url: url, maxPixel: maxPixel) else { continue }
                await PageImageCache.shared.store(loaded.image, for: url, maxPixel: maxPixel)
            }
        }
    }

    private func key(_ url: URL, _ maxPixel: CGFloat) -> String {
        "\(url.path)|\(Int(maxPixel.rounded()))"
    }
}
