import ReaderCore
import SwiftUI
import UIKit

/// A cover image as a cover view draws it, sent up the view tree so a series page can take its accent from it.
/// Equal only to the same image object, so redrawing the same cover does not run the picker again.
struct CoverImage: Equatable, @unchecked Sendable {
    let image: UIImage

    init?(_ image: UIImage?) {
        guard let image else { return nil }
        self.image = image
    }

    static func == (a: CoverImage, b: CoverImage) -> Bool { a.image === b.image }
}

struct CoverImageKey: PreferenceKey {
    static var defaultValue: CoverImage? { nil }

    static func reduce(value: inout CoverImage?, nextValue: () -> CoverImage?) {
        value = value ?? nextValue()
    }
}

extension View {
    /// Offers the cover this view draws to a series page above it. Every cover view does this; only the series page reads it.
    func publishesCover(_ image: UIImage?) -> some View {
        preference(key: CoverImageKey.self, value: CoverImage(image))
    }
}

private struct SeriesAccentKey: EnvironmentKey {
    static var defaultValue: Color { Theme.accent }
}

extension EnvironmentValues {
    /// The accent on a series page and the sheets it opens: the cover's colour, or `Theme.accent` for a cover without one.
    var seriesAccent: Color {
        get { self[SeriesAccentKey.self] }
        set { self[SeriesAccentKey.self] = newValue }
    }
}

enum SeriesAccent {
    /// The page the dark accent is measured against.
    static let darkPage = CoverAccent.RGB(hex: Theme.darkPageHex)

    /// The cover's accent as a colour that follows the appearance, or nil to keep `Theme.accent`.
    /// The cover is drawn at 32 by 48 first, which is quick enough to do where it is asked.
    static func color(for image: UIImage?) -> Color? {
        guard let cgImage = image?.cgImage else { return nil }
        let width = CoverAccent.sampleWidth, height = CoverAccent.sampleHeight
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn, let accent = CoverAccent.from(rgba: pixels, darkPage: darkPage) else { return nil }
        return Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? accent.dark : accent.light
            return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
    }
}
