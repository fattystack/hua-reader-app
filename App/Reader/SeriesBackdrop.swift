import ReaderCore
import SwiftUI
import UIKit

/// Where the series page's header ends, in window coordinates, as the page scrolls. Only the backdrop reads it, so the page
/// itself is not redrawn on every frame of a scroll.
@MainActor @Observable
final class SeriesBackdropScroll {
    /// The header's bottom edge, where it was last seen.
    var headerBottom: CGFloat?
    /// The header's row is on screen. A row scrolled away is taken out of the list without a last move, and a page pushed
    /// over this one and popped again leaves the header where it was, so whether to draw goes by this and not by the edge.
    var headerOnScreen = false

    /// Where the backdrop ends, or nil when there is nothing of it to draw.
    var bottom: CGFloat? { headerOnScreen ? headerBottom : nil }
}

/// The cover, blurred and faded into the page, behind the top of a series page: from the top of the screen, under the status
/// and navigation bars, to a little below the header. Its bottom edge moves with the header as the page scrolls, and the
/// picture stays centred in what is left, so it drifts at half the speed of the page; pulling the page down stretches it.
/// The page colour lies over all of it at half strength and its last `fadeHeight` points fade into the page, so the title
/// reads over it in Light and Dark alike.
struct SeriesBackdrop: View {
    /// The small blurred cover from `SeriesBackdropArt.image(from:)`.
    let image: UIImage
    let scroll: SeriesBackdropScroll

    /// How far the backdrop runs on past the bottom of the header.
    private static let overhang: CGFloat = 28
    /// The fade into the page at the bottom. A fixed height, so it keeps its shape as the backdrop shrinks under a scroll.
    private static let fadeHeight: CGFloat = 150

    var body: some View {
        // Read here rather than inside the reader, so a scroll redraws this view.
        let bottom = scroll.bottom
        GeometryReader { proxy in
            let height = bottom.map { $0 - proxy.frame(in: .global).minY + Self.overhang } ?? 0
            if height > 0 {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: height)
                    .overlay { Theme.background.opacity(0.5) }
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [Theme.background.opacity(0), Theme.background], startPoint: .top, endPoint: .bottom)
                            .frame(height: Self.fadeHeight)
                    }
                    .clipped()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum SeriesBackdropArt {
    /// The cover drawn `CoverBackdrop.sampleWidth` pixels across and blurred, ready to stretch across the page; nil for a
    /// cover with no bitmap. Quick enough to run where the cover arrives, like the accent.
    static func image(from cover: UIImage?) -> UIImage? {
        guard let cgImage = cover?.cgImage else { return nil }
        let width = CoverBackdrop.sampleWidth
        let height = CoverBackdrop.sampleHeight(width: cgImage.width, height: cgImage.height)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: info
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        let blurred = CoverBackdrop.blurred(rgba: pixels, width: width, height: height)
        guard let provider = CGDataProvider(data: Data(blurred) as CFData),
              let result = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                  space: space, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider,
                  decode: nil, shouldInterpolate: true, intent: .defaultIntent
              )
        else { return nil }
        return UIImage(cgImage: result)
    }
}
