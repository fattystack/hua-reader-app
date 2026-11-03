import XCTest
import ZIPFoundation
@testable import ReaderCore

final class ArchiveTests: XCTestCase {
    func testStoreAndDeflateOrdering() throws {
        for method in [CompressionMethod.none, CompressionMethod.deflate] {
            let archiveURL = try makeArchive(
                entries: [
                    ("My Comic/page10.png", fakePNG(width: 10, height: 10)),
                    ("My Comic/page2.png", fakePNG(width: 2, height: 2)),
                    ("My Comic/page1.jpg", fakeJPEG(width: 1, height: 1)),
                    ("My Comic/ComicInfo.xml", Data("<ComicInfo/>".utf8)),
                    ("__MACOSX/My Comic/._page1.jpg", Data("junk".utf8)),
                    ("My Comic/.hidden.png", fakePNG(width: 5, height: 5)),
                    ("../../escaped.png", fakePNG(width: 3, height: 4)),
                ],
                method: method
            )
            let pages = try ComicArchive.listPages(at: archiveURL)
            XCTAssertEqual(
                pages.map(\.path),
                ["../../escaped.png", "My Comic/page1.jpg", "My Comic/page2.png", "My Comic/page10.png"]
            )

            let destination = archiveURL.deletingLastPathComponent().appendingPathComponent("out-\(method.rawValue).jpg")
            let first = try XCTUnwrap(pages.first { $0.path == "My Comic/page1.jpg" })
            let escaped = try XCTUnwrap(pages.first { $0.path == "../../escaped.png" })
            let safe = archiveURL.deletingLastPathComponent().appendingPathComponent("safe.png")
            try ComicArchive.extract(pages: [first, escaped], from: archiveURL, to: [destination, safe])
            XCTAssertEqual(ImageHeader.pixelSize(at: destination), PixelSize(width: 1, height: 1))
            XCTAssertTrue(FileManager.default.fileExists(atPath: safe.path))
            let outside = archiveURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("escaped.png")
            XCTAssertFalse(FileManager.default.fileExists(atPath: outside.path))
            XCTAssertEqual(ImageHeader.pixelSize(at: safe), PixelSize(width: 3, height: 4))
        }
    }

    func testArchiveWithNoImagesIsRejected() throws {
        let url = try makeArchive(entries: [("readme.txt", Data("hello".utf8))], method: .none)
        XCTAssertThrowsError(try ComicArchive.listPages(at: url)) { error in
            XCTAssertEqual(error as? ComicArchiveError, .noImages)
        }
    }

    func testPageUncompressedCap() throws {
        let url = try makeArchive(entries: [("a.png", fakePNG(width: 8, height: 8))], method: .none)
        XCTAssertThrowsError(try ComicArchive.listPages(at: url, maxPageBytes: 10, maxTotalBytes: 10_000)) { error in
            XCTAssertEqual(error as? ComicArchiveError, .pageTooLarge("a.png"))
        }
        XCTAssertEqual(ComicArchive.maxUncompressedPageBytes, 200 * 1024 * 1024)
    }

    func testTotalUncompressedCap() throws {
        let png = fakePNG(width: 8, height: 8)
        let url = try makeArchive(
            entries: [("a.png", png), ("b.png", png)],
            method: .none
        )
        XCTAssertThrowsError(try ComicArchive.listPages(at: url, maxPageBytes: 100, maxTotalBytes: 30)) { error in
            XCTAssertEqual(error as? ComicArchiveError, .archiveTooLarge)
        }
        XCTAssertEqual(ComicArchive.maxUncompressedArchiveBytes, 2 * 1024 * 1024 * 1024)
    }

    /// A crafted archive can say its pages are small and inflate to far more. The bytes that come out are what count
    /// against both limits, and the page cut off isn't left behind.
    func testPageThatInflatesPastItsClaimedSizeIsStopped() throws {
        let url = try makeArchive(entries: [("a.png", fakePNG(width: 8, height: 8) + Data(count: 1 << 20))], method: .deflate)
        var bytes = [UInt8](try Data(contentsOf: url))
        func claim(_ size: UInt32, at offset: Int) {
            for i in 0..<4 { bytes[offset + i] = UInt8(truncatingIfNeeded: size >> UInt32(8 * i)) }
        }
        let eocd = try XCTUnwrap((0...(bytes.count - 22)).reversed().first { bytes[$0..<($0 + 4)].elementsEqual([0x50, 0x4B, 0x05, 0x06]) })
        let cd = (0..<4).reduce(0) { $0 | Int(bytes[eocd + 16 + $1]) << (8 * $1) }
        XCTAssertEqual(Array(bytes[0..<4]), [0x50, 0x4B, 0x03, 0x04])
        XCTAssertEqual(Array(bytes[cd..<(cd + 4)]), [0x50, 0x4B, 0x01, 0x02])
        claim(64, at: 22) // local file header: uncompressed size
        claim(64, at: cd + 24) // central directory: uncompressed size
        try Data(bytes).write(to: url)

        let pages = try ComicArchive.listPages(at: url, maxPageBytes: 4096, maxTotalBytes: 1 << 30)
        XCTAssertEqual(pages.map(\.uncompressedSize), [64])
        let destination = url.deletingLastPathComponent().appendingPathComponent("inflated.png")
        XCTAssertThrowsError(try ComicArchive.extract(pages: pages, from: url, to: [destination], maxPageBytes: 4096, maxTotalBytes: 1 << 30)) { error in
            XCTAssertEqual(error as? ComicArchiveError, .pageTooLarge("a.png"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertThrowsError(try ComicArchive.extract(pages: pages, from: url, to: [destination], maxPageBytes: 1 << 30, maxTotalBytes: 4096)) { error in
            XCTAssertEqual(error as? ComicArchiveError, .archiveTooLarge)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    /// A stored page has no compression to trip over, so only its checksum shows the damage.
    func testDamagedPageIsRejected() throws {
        let page = fakePNG(width: 8, height: 8)
        let url = try makeArchive(entries: [("a.png", page)], method: .none)
        var bytes = try Data(contentsOf: url)
        bytes[try XCTUnwrap(bytes.range(of: page)).upperBound - 1] ^= 0xFF
        try bytes.write(to: url)

        let pages = try ComicArchive.listPages(at: url)
        let destination = url.deletingLastPathComponent().appendingPathComponent("damaged.png")
        XCTAssertThrowsError(try ComicArchive.extract(pages: pages, from: url, to: [destination])) { error in
            XCTAssertEqual(error as? ComicArchiveError, .extractionFailed("a.png"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testTruncatedZipIsRejected() throws {
        let good = try makeArchive(entries: [("a.png", fakePNG(width: 8, height: 8))], method: .none)
        let bytes = try Data(contentsOf: good)
        let url = good.deletingLastPathComponent().appendingPathComponent("cut.cbz")
        try bytes.prefix(bytes.count / 2).write(to: url)
        XCTAssertThrowsError(try ComicArchive.listPages(at: url)) { error in
            XCTAssertEqual(error as? ComicArchiveError, .unreadable)
        }
    }

    func testNonZipIsRejected() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("not-\(UUID().uuidString).cbz")
        try Data(count: 100).write(to: url)
        XCTAssertThrowsError(try ComicArchive.listPages(at: url)) { error in
            XCTAssertEqual(error as? ComicArchiveError, .unreadable)
        }
    }
}

private func makeArchive(entries: [(String, Data)], method: CompressionMethod) throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("zip-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("book.cbz")
    let archive = try Archive(url: url, accessMode: .create)
    for (path, data) in entries {
        try archive.addEntry(
            with: path,
            type: .file,
            uncompressedSize: Int64(data.count),
            compressionMethod: method,
            provider: { position, size in
                let start = Int(position)
                guard start < data.count else { return Data() }
                let end = min(start + size, data.count)
                return data.subdata(in: start..<end)
            }
        )
    }
    return url
}

private func fakePNG(width: UInt32, height: UInt32) -> Data {
    var data = Data(count: 24)
    data[0] = 0x89
    data[1] = 0x50
    data[2] = 0x4E
    data[3] = 0x47
    data[16] = UInt8((width >> 24) & 0xFF)
    data[17] = UInt8((width >> 16) & 0xFF)
    data[18] = UInt8((width >> 8) & 0xFF)
    data[19] = UInt8(width & 0xFF)
    data[20] = UInt8((height >> 24) & 0xFF)
    data[21] = UInt8((height >> 16) & 0xFF)
    data[22] = UInt8((height >> 8) & 0xFF)
    data[23] = UInt8(height & 0xFF)
    return data
}

private func fakeJPEG(width: UInt16, height: UInt16) -> Data {
    var data = Data(count: 41)
    data[0] = 0xFF
    data[1] = 0xD8
    data[2] = 0xFF
    data[3] = 0xE0
    data[4] = 0
    data[5] = 16
    data[20] = 0xFF
    data[21] = 0xC0
    data[22] = 0
    data[23] = 17
    data[24] = 8
    data[25] = UInt8(height >> 8)
    data[26] = UInt8(height & 0xFF)
    data[27] = UInt8(width >> 8)
    data[28] = UInt8(width & 0xFF)
    data[39] = 0xFF
    data[40] = 0xD9
    return data
}
