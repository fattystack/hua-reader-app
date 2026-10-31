import Foundation
import Testing
@testable import Reader

@Suite struct ImportPathTests {
    /// On device the library lives under `/private/var`. A destination that does not exist yet
    /// must still count as inside its (existing) folder, or every download fails with "Couldn't copy".
    @Test func newFileUnderExistingPrivateVarFolderIsInside() throws {
        // /var/tmp is a symlink to /private/var/tmp on macOS and iOS, like the on-device container paths.
        let base = URL(fileURLWithPath: "/private/var/tmp", isDirectory: true)
        let folder = base.appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(folder.path.hasPrefix("/private/var"))

        let destination = folder.appendingPathComponent("p0001.jpg", isDirectory: false)
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(ComicImporter.isDirectChild(destination, of: folder))

        let aliased = URL(fileURLWithPath: String(folder.path.dropFirst("/private".count)), isDirectory: true)
        #expect(ComicImporter.isDirectChild(destination, of: aliased))
    }

    @Test func fileOutsideFolderIsRejected() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sibling = folder.deletingLastPathComponent().appendingPathComponent("escape.jpg")
        #expect(!ComicImporter.isDirectChild(sibling, of: folder))
        let nested = folder.appendingPathComponent("sub/escape.jpg")
        #expect(!ComicImporter.isDirectChild(nested, of: folder))
    }
}
