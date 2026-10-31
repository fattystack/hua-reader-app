import Foundation
import ReaderCore
import Testing
@testable import Reader

@Suite struct NovelImportTests {
    private func temporaryFolder() throws -> URL {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("novel-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func epubBecomesANovelWhenNovelsAreOn() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("Ashen Tide Vol 1.epub")
        try EPUBWriter.writeSample(to: source, title: "Ashen Tide", author: "Mika Sato")
        let library = folder.appendingPathComponent("Library", isDirectory: true)
        let staged = try ComicImporter.stage([source], inbox: folder.appendingPathComponent("inbox", isDirectory: true))
        let batch = ComicImporter.build(staged: staged, libraryRoot: library, fallbackDate: "today", pdfLongSide: 2000, novels: true) { _ in }
        #expect(batch.errors.isEmpty)
        let comic = try #require(batch.comics.first)
        #expect(comic.title == "Ashen Tide Vol 1")
        #expect(comic.contentTypeRaw == "novel")
        #expect(comic.sourceRaw == "epub")
        #expect(comic.pageCount == 3)
        let directory = LibraryFiles.directory(id: comic.id, root: library)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent(comic.coverFileName).path))
        #expect(FileManager.default.fileExists(atPath: LibraryFiles.novelURL(id: comic.id, root: library).path))
        let manifest = try NovelManifest.decode(try Data(contentsOf: directory.appendingPathComponent(NovelManifest.fileName)))
        #expect(manifest.title == "Ashen Tide")
        #expect(manifest.chapters.map(\.title) == ["Chapter 1: The Harbour", "Chapter 2: The Long Road", "Chapter 3: Ashfall"])
    }

    @Test func epubIsRefusedWhenNovelsAreOff() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("Book.epub")
        try EPUBWriter.writeSample(to: source)
        let staged = try ComicImporter.stage([source], inbox: folder.appendingPathComponent("inbox", isDirectory: true))
        let batch = ComicImporter.build(staged: staged, libraryRoot: folder.appendingPathComponent("Library"), fallbackDate: "today", pdfLongSide: 2000) { _ in }
        #expect(batch.comics.isEmpty)
        #expect(batch.errors == ["Book.epub: unsupported file type. Use CBZ, ZIP, PDF or images."])
    }
}
