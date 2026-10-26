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
        let seed = arguments.contains("-UITestSeedLibrary")
        let onboarding = arguments.contains("-UITestShowOnboarding")
        guard seed || onboarding || arguments.contains("-UITestReset") else { return }
        // Only the onboarding run shows the intro; every other UI test skips it.
        UserDefaults.standard.set(!onboarding, forKey: "hasSeenOnboarding")

        let context = container.mainContext
        try? context.delete(model: ComicRecord.self)
        try? context.delete(model: CategoryRecord.self)
        try? FileManager.default.removeItem(at: LibraryFiles.root())
        for key in ["librarySort", "categoryFilter", "appearance", "watchedFolderBookmark", "watchedFolderSeen"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        if seed {
            let now = Date.now
            for (index, sample) in samples.enumerated() {
                if let comic = write(sample, addedAt: now.addingTimeInterval(-Double(index))) {
                    context.insert(comic)
                }
            }
        }
        try? context.save()
    }

    /// `-UITestImportFixtures`: a generated 3-page PDF and a corrupt CBZ, for the import and error paths.
    static func importFixtures() -> [URL] {
        guard ProcessInfo.processInfo.arguments.contains("-UITestImportFixtures") else { return [] }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("fixtures-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let pdf = directory.appendingPathComponent("Sample PDF.pdf")
        writeSamplePDF(to: pdf)
        let corrupt = directory.appendingPathComponent("Broken.cbz")
        try? Data(count: 100).write(to: corrupt)
        return [pdf, corrupt]
    }

    /// `-UITestWatchedFolder`: a temp folder holding one PDF, to watch without the system folder picker.
    static func watchedFolderFixture() -> URL? {
        guard ProcessInfo.processInfo.arguments.contains("-UITestWatchedFolder") else { return nil }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Watched Comics", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        writeSamplePDF(to: directory.appendingPathComponent("Dropped In Folder.pdf"))
        return directory
    }

    private static func writeSamplePDF(to pdf: URL) {
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        try? UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: pdf) { context in
            for number in 1...3 {
                context.beginPage()
                UIColor(hue: CGFloat(number) / 4, saturation: 0.4, brightness: 0.9, alpha: 1).setFill()
                context.fill(bounds)
                ("Page \(number)" as NSString).draw(
                    at: CGPoint(x: 200, y: 340),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 60, weight: .bold)]
                )
            }
        }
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
