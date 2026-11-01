@testable import Reader
import ReaderCore
import UIKit
import XCTest

/// A page a source cut into pieces decodes as one image: the pieces stacked top to bottom, at the size the whole is drawn.
@MainActor
final class JoinedPageDecodeTests: XCTestCase {
    func testPiecesStackTopToBottom() throws {
        let top = try piece(.red, height: 124)
        let strip = try piece(.blue, height: 18)
        defer { remove(top, strip) }
        let joined = try XCTUnwrap(PageDecoder.load(urls: [top, strip], box: DecodeBox(width: nil, height: nil)))
        let pixels = try flatten(joined.image)
        XCTAssertEqual(pixels.width, 100)
        XCTAssertEqual(pixels.height, 142)
        XCTAssertTrue(pixels.isRed(x: 50, y: 10))
        XCTAssertTrue(pixels.isRed(x: 50, y: 120))
        XCTAssertTrue(pixels.isBlue(x: 50, y: 128))
        XCTAssertTrue(pixels.isBlue(x: 50, y: 140))
    }

    func testTheWholePageFitsTheBox() throws {
        let top = try piece(.red, height: 124)
        let strip = try piece(.blue, height: 18)
        defer { remove(top, strip) }
        let joined = try XCTUnwrap(PageDecoder.load(urls: [top, strip], box: DecodeBox(width: 50, height: nil)))
        let pixels = try flatten(joined.image)
        XCTAssertEqual(pixels.width, 50)
        XCTAssertEqual(pixels.height, 71)
        XCTAssertTrue(pixels.isRed(x: 25, y: 5))
        XCTAssertTrue(pixels.isBlue(x: 25, y: 68))
    }

    func testOneImageIsThePlainPage() throws {
        let only = try piece(.red, height: 140)
        defer { remove(only) }
        let page = try XCTUnwrap(PageDecoder.load(urls: [only], box: DecodeBox(width: nil, height: nil)))
        XCTAssertEqual(page.image.size, CGSize(width: 100, height: 140))
    }

    func testAMissingPieceFails() throws {
        let top = try piece(.red, height: 124)
        defer { remove(top) }
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).png")
        XCTAssertNil(PageDecoder.load(urls: [top, gone], box: DecodeBox(width: nil, height: nil)))
    }

    /// A 100 px wide sRGB PNG of one colour.
    private func piece(_ color: UIColor, height: CGFloat) throws -> URL {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: CGSize(width: 100, height: height), format: format).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 100, height: height))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("piece-\(UUID().uuidString).png")
        try XCTUnwrap(image.pngData()).write(to: url)
        return url
    }

    private func remove(_ urls: URL...) {
        urls.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        private func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let offset = (y * width + x) * 4
            return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
        }

        func isRed(x: Int, y: Int) -> Bool { let (r, g, b) = rgb(x, y); return r > 200 && g < 60 && b < 60 }
        func isBlue(x: Int, y: Int) -> Bool { let (r, g, b) = rgb(x, y); return b > 200 && r < 60 && g < 60 }
    }

    /// The image's pixels, top row first, as RGBA.
    private func flatten(_ image: UIImage) throws -> Pixels {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.preferredRange = .standard
        let drawn = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }
        let cgImage = try XCTUnwrap(drawn.cgImage)
        let width = cgImage.width
        let height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drew = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        XCTAssertTrue(drew)
        return Pixels(width: width, height: height, bytes: bytes)
    }
}
