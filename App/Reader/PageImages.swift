import Foundation
import ImageIO
import os
import ReaderCore
import UIKit
import UniformTypeIdentifiers

struct LoadedImage: @unchecked Sendable {
    let image: UIImage
}

enum PageDecoder {
    nonisolated static func load(url: URL, maxPixel: CGFloat, crop: Bool = false) -> LoadedImage? {
        load(url: url, box: .square(Double(maxPixel)), crop: crop)
    }

    /// Decodes the page at the size it is drawn in `box`, never above its own pixels.
    /// ImageIO's downsampling is sharper than shrinking a bigger bitmap on screen.
    nonisolated static func load(url: URL, box: DecodeBox, crop: Bool = false) -> LoadedImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        let native = pixelSize(of: source)
        let maxPixel = native.map { box.longSide(for: $0) } ?? box.longSide(for: PixelSize(width: 8192, height: 8192))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return LoadedImage(image: displayReady(UIImage(cgImage: crop ? trimmed(image) : image)))
    }

    /// A page on screen: one image, or the pieces of a page a source cut up (`PageJoin`), stacked top to bottom into one
    /// bitmap the size the whole page is drawn in `box`. Nil when any piece can't be read.
    nonisolated static func load(urls: [URL], box: DecodeBox, crop: Bool = false) -> LoadedImage? {
        guard urls.count > 1 else { return urls.first.flatMap { load(url: $0, box: box, crop: crop) } }
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        var pieces: [(source: CGImageSource, size: PixelSize)] = []
        var transparent = false
        for url in urls {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions), let size = pixelSize(of: source) else { return nil }
            pieces.append((source, size))
            transparent = transparent || hasAlpha(source)
        }
        let width = pieces.map { $0.size.width }.max() ?? 1
        let whole = PixelSize(width: width, height: pieces.reduce(0) { $0 + $1.size.height })
        // Never above the pieces' own pixels: `longSide` does not enlarge.
        let scale = Double(box.longSide(for: whole)) / Double(max(whole.width, whole.height))
        let drawnWidth = max(1, Int((Double(width) * scale).rounded()))
        let heights = pieces.map { max(1, Int((Double($0.size.height) * scale).rounded())) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: drawnWidth, height: heights.reduce(0, +), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  // Clear where a piece is transparent, so the reader's background shows through as it does on a single page.
                  bitmapInfo: (transparent ? CGImageAlphaInfo.premultipliedFirst : .noneSkipFirst).rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }
        context.interpolationQuality = .high
        // Core Graphics counts up from the bottom, so the first piece goes at the top.
        var top = heights.reduce(0, +)
        for (piece, height) in zip(pieces, heights) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: max(1, max(drawnWidth, height)),
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(piece.source, 0, options as CFDictionary) else { return nil }
            top -= height
            context.draw(image, in: CGRect(x: 0, y: top, width: drawnWidth, height: height))
        }
        guard let joined = context.makeImage() else { return nil }
        return LoadedImage(image: displayReady(UIImage(cgImage: crop ? trimmed(joined) : joined)))
    }

    private nonisolated static func hasAlpha(_ source: CGImageSource) -> Bool {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return properties?[kCGImagePropertyHasAlpha] as? Bool ?? false
    }

    /// The bitmap in the form the screen draws, made here off the main thread. A page left as decoded (grayscale, an
    /// embedded colour profile, a cropped sub-image) is converted by Core Animation on the main thread the first time it
    /// is shown, which is in the middle of a page turn.
    /// Only screen-sized pages: preparing briefly holds a second copy, which a zoom decode or a long strip can't afford.
    private nonisolated static func displayReady(_ image: UIImage) -> UIImage {
        guard let cgImage = image.cgImage, cgImage.width * cgImage.height <= 8_000_000 else { return image }
        return image.preparingForDisplay() ?? image
    }

    /// Decodes image bytes downsampled to `maxPixel` on its long side, never above its own pixels.
    nonisolated static func load(data: Data, maxPixel: CGFloat) -> LoadedImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let native = pixelSize(of: source)
        let longSide = native.map { CGFloat(max($0.width, $0.height)) } ?? maxPixel
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, min(maxPixel, longSide)),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return LoadedImage(image: UIImage(cgImage: image))
    }

    /// Cuts plain scan margins. The margins are found on a small grayscale copy so the scan stays cheap.
    private nonisolated static func trimmed(_ image: CGImage) -> CGImage {
        let scale = min(1, 256 / CGFloat(max(image.width, image.height)))
        let width = max(1, Int(CGFloat(image.width) * scale))
        let height = max(1, Int(CGFloat(image.height) * scale))
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn, let insets = PageBorders.insets(luminance: pixels, width: width, height: height) else { return image }
        let sx = CGFloat(image.width) / CGFloat(width)
        let sy = CGFloat(image.height) / CGFloat(height)
        // Rounded inward, so the cut never reaches into the art.
        let left = floor(CGFloat(insets.left) * sx), top = floor(CGFloat(insets.top) * sy)
        let right = floor(CGFloat(insets.right) * sx), bottom = floor(CGFloat(insets.bottom) * sy)
        let rect = CGRect(x: left, y: top, width: CGFloat(image.width) - left - right, height: CGFloat(image.height) - top - bottom)
        return image.cropping(to: rect) ?? image
    }

    nonisolated static func pixelSize(at url: URL) -> PixelSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return pixelSize(of: source)
    }

    /// Oriented size: EXIF-rotated pages report width and height the way they are drawn.
    private nonisolated static func pixelSize(of source: CGImageSource) -> PixelSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = intValue(properties[kCGImagePropertyPixelWidth]),
              let height = intValue(properties[kCGImagePropertyPixelHeight]),
              width > 0, height > 0
        else { return nil }
        let orientation = intValue(properties[kCGImagePropertyOrientation]) ?? 1
        return orientation >= 5 ? PixelSize(width: height, height: width) : PixelSize(width: width, height: height)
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
        // The byte limit bounds memory; a count of 12 also evicted every small cover in a scrolled grid,
        // so scrolling back re-decoded them and they flashed in again.
        images.countLimit = 400
        images.totalCostLimit = 150_000_000
    }

    func image(for url: URL, maxPixel: CGFloat, crop: Bool = false) -> UIImage? {
        image(for: url, box: .square(Double(maxPixel)), crop: crop)
    }

    func image(for url: URL, box: DecodeBox, crop: Bool = false) -> UIImage? {
        image(for: [url], box: box, crop: crop)
    }

    /// A page on screen: one image, or the pieces of a cut page joined into one.
    func image(for page: [URL], box: DecodeBox, crop: Bool = false) -> UIImage? {
        images.object(forKey: key(page, box, crop))
    }

    func store(_ image: UIImage, for url: URL, maxPixel: CGFloat, crop: Bool = false) {
        store(image, for: [url], box: .square(Double(maxPixel)), crop: crop)
    }

    func store(_ image: UIImage, for url: URL, box: DecodeBox, crop: Bool = false) {
        store(image, for: [url], box: box, crop: crop)
    }

    func store(_ image: UIImage, for page: [URL], box: DecodeBox, crop: Bool = false) {
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        images.setObject(image, forKey: key(page, box, crop), cost: cost)
    }

    func removeAll() {
        images.removeAllObjects()
    }

    /// Decodes off the main thread; ImageIO downsamples to fit `box`.
    func preload(_ urls: [URL], box: DecodeBox, crop: Bool = false) {
        preload(pages: urls.map { [$0] }, box: box, crop: crop)
    }

    /// Pages on screen, each one image or the pieces of a cut page.
    func preload(pages: [[URL]], box: DecodeBox, crop: Bool = false) {
        let missing = pages.filter { !$0.isEmpty && image(for: $0, box: box, crop: crop) == nil }
        guard !missing.isEmpty else { return }
        Task.detached(priority: .utility) {
            for page in missing {
                _ = await PageImageCache.shared.decoded(page, box: box, crop: crop, priority: .utility)
            }
        }
    }

    /// Decodes running now, by cache key. Prefetch and the page on screen ask for the same pages; without this both
    /// decoded them (two full-size bitmaps at once, during the page-turn animation).
    private let inflight = OSAllocatedUnfairLock(initialState: [String: Task<LoadedImage?, Never>]())

    /// The page at `box`, from the cache, else from a decode already running for it, else from a new one, off the
    /// main thread. The result is stored in the cache.
    func decoded(_ url: URL, box: DecodeBox, crop: Bool = false, priority: TaskPriority = .userInitiated) async -> LoadedImage? {
        await decoded([url], box: box, crop: crop, priority: priority)
    }

    /// A page on screen, one image or the pieces of a cut page joined into one, the same way.
    func decoded(_ page: [URL], box: DecodeBox, crop: Bool = false, priority: TaskPriority = .userInitiated) async -> LoadedImage? {
        if let hit = image(for: page, box: box, crop: crop) { return LoadedImage(image: hit) }
        let name = key(page, box, crop) as String
        let task = inflight.withLock { running -> Task<LoadedImage?, Never> in
            if let existing = running[name] { return existing }
            let started = Task.detached(priority: priority) { () -> LoadedImage? in
                let loaded = PageDecoder.load(urls: page, box: box, crop: crop)
                if let loaded { PageImageCache.shared.store(loaded.image, for: page, box: box, crop: crop) }
                PageImageCache.shared.finished(name)
                return loaded
            }
            running[name] = started
            return started
        }
        return await task.value
    }

    private func finished(_ name: String) {
        inflight.withLock { $0[name] = nil }
    }

    /// One image keys as its path, as before joined pages existed; a joined page as its pieces' paths in order.
    private func key(_ page: [URL], _ box: DecodeBox, _ crop: Bool) -> NSString {
        "\(page.map(\.path).joined(separator: "+"))|\(box.key)\(crop ? "|crop" : "")" as NSString
    }
}

/// Covers and icons fetched from sources and servers. `UIImage(data:)` defers decoding to the first draw, which then
/// happens on the main thread at full size, so a scrolling grid of web covers stutters. These are decoded off the main
/// thread, at no more than the size a cover is drawn (a 116 pt cover at 3x), and kept in memory by link.
@MainActor
enum RemoteCoverCache {
    /// Long side in pixels: the series page cover (174 pt tall) at 3x.
    static let maxPixel: CGFloat = 540
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        return cache
    }()

    static func image(for key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    /// Decodes `data` off the main thread and remembers it under `key`.
    static func decode(_ data: Data, key: String) async -> UIImage? {
        let maxPixel = maxPixel
        guard let loaded = await Task.detached(priority: .userInitiated, operation: {
            PageDecoder.load(data: data, maxPixel: maxPixel)
        }).value else { return nil }
        cache.setObject(loaded.image, forKey: key as NSString)
        return loaded.image
    }
}
