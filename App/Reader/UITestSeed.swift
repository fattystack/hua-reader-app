#if DEBUG
import Foundation
import ReaderCore
import SwiftData
import UIKit

/// Deterministic library for UI tests. `-UITestReset` empties the library,
/// `-UITestSeedLibrary` empties it and imports three generated sample comics.
enum UITestSeed {
    private struct Sample {
        var title: String
        var mode: ReadingMode
        var pages: Int
        var size: CGSize
    }

    private static let samples = [
        Sample(title: "Sample Manga", mode: .rtl, pages: 8, size: CGSize(width: 800, height: 1200)),
        Sample(title: "Sample Webtoon", mode: .vertical, pages: 5, size: CGSize(width: 800, height: 2400)),
        Sample(
            title: "A Very Long Title That Wraps Across Several Lines In The Library Grid",
            mode: .ltr,
            pages: 4,
            size: CGSize(width: 800, height: 1200)
        ),
    ]

    @MainActor
    static func applyIfRequested(to container: ModelContainer) {
        let arguments = ProcessInfo.processInfo.arguments
        let history = arguments.contains("-UITestSeedHistory")
        let seed = history || arguments.contains("-UITestSeedLibrary")
        let onboarding = arguments.contains("-UITestShowOnboarding")
        guard seed || onboarding || arguments.contains("-UITestReset") else { return }
        // Only the onboarding run shows the intro; every other UI test skips it.
        UserDefaults.standard.set(!onboarding, forKey: "hasSeenOnboarding")

        let context = container.mainContext
        try? context.delete(model: ComicRecord.self)
        try? context.delete(model: CategoryRecord.self)
        try? FileManager.default.removeItem(at: LibraryFiles.root())
        for key in ["librarySort", "categoryFilter", "appearance"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        if seed {
            let now = Date.now
            for (index, sample) in samples.enumerated() {
                if let comic = write(sample, addedAt: now.addingTimeInterval(-Double(index))) {
                    if history { // `-UITestSeedHistory`: manga mid-book today, webtoon finished yesterday, long title unread-ish 3 days ago
                        let pages = [3, sample.pages - 1, 1]
                        let ago: [TimeInterval] = [60, 86_400, 3 * 86_400]
                        comic.lastPage = pages[index]
                        comic.lastReadAt = now.addingTimeInterval(-ago[index])
                    }
                    context.insert(comic)
                }
            }
        }
        try? context.save()
    }

    private static func write(_ sample: Sample, addedAt: Date) -> ComicRecord? {
        let id = UUID()
        let directory = LibraryFiles.directory(id: id)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var stored: [StoredPage] = []
            for index in 0..<sample.pages {
                let name = String(format: "page-%03d.jpg", index)
                let hue = CGFloat(index) / CGFloat(sample.pages)
                guard let data = page(number: index + 1, hue: hue, size: sample.size).jpegData(compressionQuality: 0.8) else {
                    return nil
                }
                try data.write(to: directory.appendingPathComponent(name))
                stored.append(StoredPage(file: name, width: Int(sample.size.width), height: Int(sample.size.height)))
            }
            try ComicManifest(pages: stored).encode()
                .write(to: directory.appendingPathComponent("manifest.json"), options: .atomic)
            let cover = PageDecoder.writeCover(from: directory.appendingPathComponent(stored[0].file), to: directory)
                ?? stored[0].file
            return ComicRecord(
                id: id,
                title: sample.title,
                pageCount: sample.pages,
                coverFileName: cover,
                sourceRaw: "images",
                addedAt: addedAt,
                modeRaw: sample.mode.rawValue
            )
        } catch {
            return nil
        }
    }

    /// A flat colour with the page number repeated down tall pages.
    private static func page(number: Int, hue: CGFloat, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(hue: hue, saturation: 0.45, brightness: 0.9, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let text = "\(number)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: size.width * 0.5, weight: .heavy),
                .foregroundColor: UIColor.white,
            ]
            let textSize = text.size(withAttributes: attributes)
            let rows = max(1, (size.height / size.width).rounded(.down))
            let step = size.height / rows
            for row in 0..<Int(rows) {
                let centerY = step * (CGFloat(row) + 0.5)
                text.draw(
                    at: CGPoint(x: (size.width - textSize.width) / 2, y: centerY - textSize.height / 2),
                    withAttributes: attributes
                )
            }
        }
    }
}
#endif
