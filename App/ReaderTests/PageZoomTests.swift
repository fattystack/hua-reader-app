@testable import Reader
import UIKit
import XCTest

@MainActor
final class PageZoomTests: XCTestCase {
    /// Zooming past 1x decodes the page again at the zoom size; zooming out returns to the screen-sized decode.
    func testZoomDecodesAgainAtFullSize() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zoom-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let page = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: 2000), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1000, height: 2000))
        }
        try XCTUnwrap(page.pngData()).write(to: url)

        let view = ZoomingPageView(pages: [[url]], rtl: false)
        view.frame = CGRect(x: 0, y: 0, width: 200, height: 400)
        view.layoutIfNeeded()
        let imageView = try XCTUnwrap(view.subviews.flatMap(\.subviews).compactMap { $0 as? UIImageView }.first)
        func longSide() -> CGFloat { imageView.image.map { max($0.size.width, $0.size.height) } ?? 0 }
        func wait(for side: CGFloat) async throws {
            for _ in 0..<100 where longSide() != side { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertEqual(longSide(), side)
        }

        view.loadIfNeeded(maxPixel: 400)
        try await wait(for: 400)
        view.setZoomScale(2.5, animated: false)
        try await wait(for: 1000)
        view.setZoomScale(1, animated: false)
        XCTAssertEqual(longSide(), 400)
    }
}
