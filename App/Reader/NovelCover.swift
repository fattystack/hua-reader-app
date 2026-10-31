import Foundation
import UIKit

/// A plain cover for a novel whose EPUB has no cover image: the title and author on a flat colour that follows the title.
enum NovelCover {
    nonisolated static func write(title: String, author: String?, to directory: URL) -> String? {
        let size = CGSize(width: 480, height: 720)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let hash = title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(hue: CGFloat(hash) / 360, saturation: 0.35, brightness: 0.45, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.white.withAlphaComponent(0.12).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 24, height: size.height))
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .left
            paragraph.lineBreakMode = .byWordWrapping
            let box = CGRect(x: 56, y: 120, width: size.width - 96, height: 420)
            (title as NSString).draw(
                with: box, options: [.usesLineFragmentOrigin],
                attributes: [.font: UIFont.systemFont(ofSize: 44, weight: .bold), .foregroundColor: UIColor.white, .paragraphStyle: paragraph],
                context: nil
            )
            if let author, !author.isEmpty {
                let authorBox = CGRect(x: 56, y: 580, width: size.width - 96, height: 80)
                (author as NSString).draw(
                    with: authorBox, options: [.usesLineFragmentOrigin],
                    attributes: [.font: UIFont.systemFont(ofSize: 24, weight: .medium), .foregroundColor: UIColor.white.withAlphaComponent(0.8), .paragraphStyle: paragraph],
                    context: nil
                )
            }
        }
        guard let data = image.jpegData(compressionQuality: 0.85) else { return nil }
        do {
            try data.write(to: directory.appendingPathComponent("cover.jpg"))
            return "cover.jpg"
        } catch {
            return nil
        }
    }
}
