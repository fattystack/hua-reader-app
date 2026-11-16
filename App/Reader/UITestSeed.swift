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
        // UI tests know the zones. A real launch still shows the hint the first time.
        if arguments.contains(where: { $0.hasPrefix("-UITest") }) {
            UserDefaults.standard.set(true, forKey: ReaderTapHint.seenKey)
        }
        let history = arguments.contains("-UITestSeedHistory")
        let large = arguments.contains("-UITestSeedLarge")
        // `-UITestSeedNovel`: the three comics plus a generated EPUB.
        let novel = arguments.contains("-UITestSeedNovel")
        let seed = history || novel || arguments.contains("-UITestSeedLibrary")
        let onboarding = arguments.contains("-UITestShowOnboarding")
        guard seed || large || onboarding || arguments.contains("-UITestReset") else { return }
        // Only the onboarding run shows the intro; every other UI test skips it.
        UserDefaults.standard.set(!onboarding, forKey: "hasSeenOnboarding")

        let context = container.mainContext
        // One record at a time: the batch `delete(model:)` left the last run's records in place in this two-store
        // container, so they piled up as duplicate cards whose files were gone.
        func deleteAll<T: PersistentModel>(_: T.Type) {
            for record in (try? context.fetch(FetchDescriptor<T>())) ?? [] { context.delete(record) }
        }
        deleteAll(ComicRecord.self)
        deleteAll(CategoryRecord.self)
        deleteAll(UpdateRecord.self)
        deleteAll(SavedSeries.self)
        try? FileManager.default.removeItem(at: LibraryFiles.root())
        // Streamed chapters cache their pages; a run must start without the last run's.
        try? FileManager.default.removeItem(at: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("external"))
        try? FileManager.default.removeItem(at: ExternalOfflineCache.root)
        try? FileManager.default.removeItem(at: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SourceCovers"))
        // Saved server answers and series pages show before the server is asked; a run must not see the last run's.
        for saved in ["ServerResponses", "KomgaSeries", "NovelDetails", "NovelCovers"] {
            try? FileManager.default.removeItem(at: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(saved))
        }
        try? FileManager.default.removeItem(at: URL.applicationSupportDirectory.appending(path: "NovelDetails", directoryHint: .isDirectory))
        for key in ["librarySort", "categoryFilter", "appearance", "libraryGrid", "libraryUnreadOnly", "librarySource", LibraryScreenState.storageKey, "watchedFolderBookmark", "watchedFolderSeen", "updatesCheckedAt", Privacy.incognitoKey, TitleLanguages.languagesKey, TitleLanguages.hideOriginalKey, BrowseSourceMemory.pinnedKey, NightLight.enabledKey, NightLight.warmthKey, ReaderDisplaySettings.backgroundKey, ReaderDisplaySettings.brightnessKey, ReaderDisplaySettings.keepAwakeKey, ReaderDisplaySettings.spreadsKey, ReadingMode.defaultPreferenceKey, ReaderDefaultDirection.pagedLTRKey, ReaderScale.key, ReaderTapLayout.key, PageLayoutSettings.sidePaddingKey, PageLayoutSettings.cropBordersKey, NovelReaderSettings.key] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix(RemoteReaderView.modeDefaultsKey("")) || key.hasPrefix(ReaderSessionSettings.keyPrefix) {
            UserDefaults.standard.removeObject(forKey: key)
        }
        if seed {
            let now = Date.now
            for (index, sample) in samples.enumerated() {
                if let comic = write(sample, addedAt: now.addingTimeInterval(-Double(index))) {
                    if history { // `-UITestSeedHistory`: manga mid-book today, webtoon finished yesterday, long title unread-ish 3 days ago
                        // Fixed clock times inside each day so the day groups never shift near midnight.
                        let calendar = Calendar.current
                        let today = calendar.startOfDay(for: now)
                        let days = [0, -1, -3].map { calendar.date(byAdding: .day, value: $0, to: today)! }
                        let slot = index % 3
                        comic.lastPage = [3, sample.pages - 1, 1][slot]
                        comic.lastReadAt = days[slot].addingTimeInterval(slot == 0 ? 300 : 12 * 3600)
                    }
                    if arguments.contains("-UITestSeries"), index == 0 { comic.seriesName = "Ashen Tide" }
                    if arguments.contains("-UITestMigrate"), index < 2 { // `-UITestMigrate`: two chapters of a server series, named like the Komga fixture's
                        comic.seriesName = "Fixture Series (Scanlated)"
                        comic.title = "Fixture Vol. \(index + 1) (Scan)"
                        comic.lastPage = index == 0 ? sample.pages - 1 : 2
                        comic.lastReadAt = now
                    }
                    context.insert(comic)
                }
            }
        }
        if novel, let record = writeNovel(addedAt: Date.now.addingTimeInterval(-10)) { context.insert(record) }
        if large { seedLarge(into: context) }
        try? context.save()
    }

    /// A three-chapter EPUB in the library, imported the way the importer lays a novel out.
    private static func writeNovel(addedAt: Date) -> ComicRecord? {
        let id = UUID()
        let directory = LibraryFiles.directory(id: id)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = LibraryFiles.novelURL(id: id)
            try EPUBWriter.writeSample(to: file, title: "Sample Novel", author: "Reader")
            let book = try EPUBArchive(url: file).book()
            let manifest = NovelManifest(title: book.package.title, author: book.package.author, language: book.package.language, chapters: book.chapters)
            try manifest.encode().write(to: directory.appendingPathComponent(NovelManifest.fileName), options: .atomic)
            guard let cover = NovelCover.write(title: "Sample Novel", author: "Reader", to: directory) else { return nil }
            let record = ComicRecord(
                id: id, title: "Sample Novel", pageCount: book.chapters.count, coverFileName: cover, sourceRaw: "epub",
                addedAt: addedAt, modeRaw: ReadingMode.ltr.rawValue
            )
            record.contentTypeRaw = ContentType.novel.stored
            return record
        } catch {
            return nil
        }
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

    /// 1,000 series whose covers hard-link one file; checks list/grid scrolling and search, not image decoding cost.
    @MainActor
    private static func seedLarge(into context: ModelContext) {
        let shared = LibraryFiles.root().appendingPathComponent("shared-cover", isDirectory: true)
        try? FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        guard let data = page(number: 0, hue: 0.6, size: CGSize(width: 400, height: 600)).jpegData(compressionQuality: 0.7),
              (try? data.write(to: shared.appendingPathComponent("cover.jpg"))) != nil else { return }
        let now = Date.now
        for index in 0..<1000 {
            let id = UUID()
            let directory = LibraryFiles.directory(id: id)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? FileManager.default.linkItem(
                at: shared.appendingPathComponent("cover.jpg"), to: directory.appendingPathComponent("cover.jpg")
            )
            let comic = ComicRecord(
                id: id, title: "Series \(index + 1)", pageCount: 10, coverFileName: "cover.jpg",
                sourceRaw: index % 2 == 0 ? "cbz" : "zip", addedAt: now.addingTimeInterval(-Double(index)),
                modeRaw: ReadingMode.rtl.rawValue
            )
            if index % 3 == 0 { comic.lastReadAt = now; comic.lastPage = 9 }
            context.insert(comic)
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
