import XCTest
@testable import ReaderCore

final class NaturalSortTests: XCTestCase {
    func testNumericOrder() {
        let names = ["page10.jpg", "page2.jpg", "page1.jpg", "Page3.jpg", "page02.jpg", "cover.jpg"]
        let sorted = names.sorted { naturalCompare($0, $1) < 0 }
        XCTAssertEqual(sorted, ["cover.jpg", "page1.jpg", "page2.jpg", "page02.jpg", "Page3.jpg", "page10.jpg"])
    }

    func testFoldersAndLongNumbers() {
        let names = ["Ch 10/001.png", "Ch 9/010.png", "Ch 9/002.png", "Ch 1/1.png"]
        let sorted = names.sorted { naturalCompare($0, $1) < 0 }
        XCTAssertEqual(sorted, ["Ch 1/1.png", "Ch 9/002.png", "Ch 9/010.png", "Ch 10/001.png"])
        XCTAssertLessThan(
            naturalCompare("a99999999999999999999.jpg", "a100000000000000000000.jpg"),
            0
        )
    }
}

final class PageListTests: XCTestCase {
    func testOrderSkipsJunkAndKeepsChapterOrder() {
        let paths = [
            "v/Ch 10/1.jpg",
            "v/Ch 2/1.jpg",
            "v/Ch 2/",
            "v/Ch 1/12.webp",
            "v/Ch 1/3.webp",
            "__MACOSX/v/._1.jpg",
            "v/.hidden.png",
            "v/notes.txt",
        ]
        XCTAssertEqual(
            PageList.orderedPagePaths(paths),
            ["v/Ch 1/3.webp", "v/Ch 1/12.webp", "v/Ch 2/1.jpg", "v/Ch 10/1.jpg"]
        )
    }

    func testKindMessages() {
        XCTAssertEqual(PageList.kind(forFileName: "Book.cbz"), .archive)
        XCTAssertEqual(PageList.kind(forFileName: "pages.ZIP"), .archive)
        XCTAssertEqual(PageList.kind(forFileName: "01.JPEG"), .image)
        XCTAssertEqual(PageList.kind(forFileName: "chapter.pdf"), .pdf)
        XCTAssertEqual(
            PageList.kind(forFileName: "book.cbr"),
            .unsupported("book.cbr: CBR/RAR isn't supported yet. Convert it to CBZ.")
        )
        XCTAssertEqual(PageList.kind(forFileName: "book.cb7"), .unsupported("book.cb7: CB7 isn't supported yet."))
        XCTAssertEqual(PageList.kind(forFileName: "notes.txt"), .unsupported("notes.txt: unsupported file type. Use CBZ, ZIP, PDF, EPUB or images."))
    }

    func testStoredNamesNeverKeepArchivePaths() {
        XCTAssertEqual(PageList.storedPageFileName(index: 0, originalName: "../../secret.PNG"), "p00001.png")
        XCTAssertEqual(PageList.storedPageFileName(index: 11, originalName: "noext"), "p00012.img")
    }

    func testImageTitles() {
        XCTAssertEqual(PageList.title(forImageNames: ["page10.jpg"], fallback: "fallback"), "page10")
        XCTAssertEqual(
            PageList.title(forImageNames: ["Chapter 01.jpg", "Chapter 02.jpg"], fallback: "fallback"),
            "Chapter"
        )
        XCTAssertEqual(PageList.title(forImageNames: ["a1.png", "b2.png"], fallback: "Images"), "Images")
    }

    func testNeighborIndices() {
        XCTAssertEqual(PageList.neighborIndices(around: 0, count: 5), [1, 2, 3])
        XCTAssertEqual(PageList.neighborIndices(around: 3, count: 5), [4, 2])
        XCTAssertEqual(PageList.neighborIndices(around: 1, count: 0), [])
    }
}

final class ImageHeaderTests: XCTestCase {
    private func bytes(_ head: [UInt8]) -> Data { Data(head + [UInt8](repeating: 0, count: 32)) }

    func testFileExtensionFromMagicBytes() {
        XCTAssertEqual(ImageHeader.fileExtension(of: bytes([0xFF, 0xD8, 0xFF, 0xE0])), "jpg")
        XCTAssertEqual(ImageHeader.fileExtension(of: bytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])), "png")
        XCTAssertEqual(ImageHeader.fileExtension(of: bytes(Array("GIF89a".utf8))), "gif")
        XCTAssertEqual(ImageHeader.fileExtension(of: bytes([0x42, 0x4D])), "bmp")
        XCTAssertEqual(ImageHeader.fileExtension(of: bytes(Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WEBP".utf8))), "webp")
        XCTAssertEqual(ImageHeader.fileExtension(of: bytes([0, 0, 0, 0x1C] + Array("ftypavif".utf8))), "avif")
        XCTAssertEqual(ImageHeader.fileExtension(of: bytes([0, 0, 0, 0x1C] + Array("ftypheic".utf8))), "heic")
        XCTAssertNil(ImageHeader.fileExtension(of: bytes(Array("<html>".utf8))))
        XCTAssertNil(ImageHeader.fileExtension(of: Data([0xFF, 0xD8])))
    }

    func testPNGAndJPEG() {
        XCTAssertEqual(ImageHeader.pixelSize(of: fakePNG(width: 800, height: 1200)), PixelSize(width: 800, height: 1200))
        XCTAssertEqual(ImageHeader.pixelSize(of: fakeJPEG(width: 720, height: 5000)), PixelSize(width: 720, height: 5000))
        XCTAssertNil(ImageHeader.pixelSize(of: Data("definitely not an image, just text".utf8)))
    }

    func testWebPAndBMP() {
        var webp = Data(count: 30)
        webp[0] = 0x52
        webp[1] = 0x49
        webp[2] = 0x46
        webp[3] = 0x46
        webp[8] = 0x57
        webp[9] = 0x45
        webp[10] = 0x42
        webp[11] = 0x50
        webp[12] = 0x56
        webp[13] = 0x50
        webp[14] = 0x38
        webp[15] = 0x58
        webp[24] = 9
        webp[27] = 19
        XCTAssertEqual(ImageHeader.pixelSize(of: webp), PixelSize(width: 10, height: 20))

        // 1024 and 512 are multiples of 256, so the 24-bit size must be assembled before adding 1.
        webp[24] = 0xFF
        webp[25] = 0x03
        webp[26] = 0
        webp[27] = 0xFF
        webp[28] = 0x01
        webp[29] = 0
        XCTAssertEqual(ImageHeader.pixelSize(of: webp), PixelSize(width: 1024, height: 512))

        var bmp = Data(count: 26)
        bmp[0] = 0x42
        bmp[1] = 0x4D
        bmp[18] = 32
        bmp[22] = 0xFF
        bmp[23] = 0xFF
        bmp[24] = 0xFF
        bmp[25] = 0xFF
        XCTAssertEqual(ImageHeader.pixelSize(of: bmp), PixelSize(width: 32, height: 1))
    }
}

final class ReadingModeTests: XCTestCase {
    func testHeuristic() {
        XCTAssertEqual(ReadingMode.suggested(for: []), .rtl)
        let mostlySquare = Array(repeating: PixelSize(width: 1000, height: 1500), count: 5)
        XCTAssertEqual(ReadingMode.suggested(for: mostlySquare), .rtl)
        var mixed = Array(repeating: PixelSize(width: 800, height: 2000), count: 3)
        mixed.append(PixelSize(width: 1000, height: 1000))
        mixed.append(PixelSize(width: 1000, height: 1000))
        XCTAssertEqual(ReadingMode.suggested(for: mixed), .rtl)
        let strips = Array(repeating: PixelSize(width: 800, height: 2000), count: 4) + [PixelSize(width: 800, height: 800)]
        XCTAssertEqual(ReadingMode.suggested(for: strips), .vertical)
        XCTAssertEqual(ReadingMode.suggested(for: [PixelSize(width: 0, height: 10)]), .vertical)
    }

    func testProgressLabels() {
        XCTAssertEqual(ReadingProgress.make(lastPage: 0, pageCount: 10, hasBeenRead: false).label, "New")
        XCTAssertEqual(ReadingProgress.make(lastPage: 0, pageCount: 10, hasBeenRead: true).label, "10%")
        XCTAssertEqual(ReadingProgress.make(lastPage: 9, pageCount: 10, hasBeenRead: true).label, "Finished")
        XCTAssertNil(ReadingProgress.make(lastPage: 0, pageCount: 10, hasBeenRead: false).fraction)
    }

    func testManifestRoundTrip() throws {
        let manifest = ComicManifest(pages: [StoredPage(file: "p00001.jpg", width: 1, height: 2)])
        let decoded = try ComicManifest.decode(try manifest.encode())
        XCTAssertEqual(decoded, manifest)
    }
}

final class LibraryOrganizerTests: XCTestCase {
    func testFilterSortAndHistory() {
        let older = Date(timeIntervalSince1970: 1_700_000_000)
        let newer = Date(timeIntervalSince1970: 1_700_100_000)
        let read = Date(timeIntervalSince1970: 1_700_200_000)
        let items = [
            LibraryItem(id: "b", title: "Volume 10", addedAt: older, lastReadAt: nil, categoryID: nil),
            LibraryItem(id: "a", title: "Volume 2", addedAt: newer, lastReadAt: read, categoryID: "cat"),
            LibraryItem(id: "c", title: "Alpha", addedAt: newer, lastReadAt: nil, categoryID: "cat"),
        ]

        let byTitle = LibraryOrganizer.arrange(items, filter: .all, sort: .title, query: "")
        XCTAssertEqual(byTitle.map(\.title), ["Alpha", "Volume 2", "Volume 10"])

        let byAdded = LibraryOrganizer.arrange(items, filter: .all, sort: .dateAdded, query: "volume")
        XCTAssertEqual(byAdded.map(\.id), ["a", "b"])

        let inCategory = LibraryOrganizer.arrange(items, filter: .category("cat"), sort: .lastRead, query: "")
        XCTAssertEqual(inCategory.map(\.id), ["a", "c"])

        let loose = LibraryOrganizer.arrange(items, filter: .uncategorized, sort: .title, query: "")
        XCTAssertEqual(loose.map(\.id), ["b"])

        XCTAssertEqual(LibraryOrganizer.recentlyRead(items).map(\.id), ["a"])
    }

    func testGroupedByDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let day1 = Date(timeIntervalSince1970: 1_700_000_000)
        func item(_ id: String, _ read: Date?) -> ReaderCore.LibraryItem {
            ReaderCore.LibraryItem(id: id, title: id, addedAt: day1, lastReadAt: read, categoryID: nil)
        }
        let groups = LibraryOrganizer.groupedByDay(
            [item("a", day1.addingTimeInterval(3600)), item("b", day1), item("c", day1.addingTimeInterval(-86400)), item("d", nil)],
            calendar: calendar
        )
        XCTAssertEqual(groups.map { $0.items.map(\.id) }, [["a", "b"], ["c"]])
    }

    func testUnreadSourceFilterAndLargeLibrary() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var items: [ReaderCore.LibraryItem] = []
        for index in 0..<2000 {
            let source: String = index % 2 == 0 ? "cbz" : "zip"
            let left: Int = index % 3 == 0 ? 0 : 5
            items.append(LibraryItem(
                id: String(index), title: "Series \(index)", addedAt: date, lastReadAt: nil, categoryID: nil,
                source: source, pagesLeft: left
            ))
        }
        XCTAssertEqual(LibraryOrganizer.arrange(items, filter: .all, sort: .title, query: "", unreadOnly: true).count, 1333)
        XCTAssertEqual(LibraryOrganizer.arrange(items, filter: .all, sort: .title, query: "", source: "zip").count, 1000)
        XCTAssertEqual(LibraryOrganizer.arrange(items, filter: .all, sort: .title, query: "series 1904", unreadOnly: true, source: "cbz").map(\.id).first, "1904")
        measure { _ = LibraryOrganizer.arrange(items, filter: .all, sort: .title, query: "series 1") }
    }

    func testCategoryNamesAndFilterKeys() {
        XCTAssertNil(CategoryName.normalized("   "))
        XCTAssertNil(CategoryName.normalized(String(repeating: "a", count: 41)))
        XCTAssertEqual(CategoryName.normalized("  Night  "), "Night")
        XCTAssertEqual(CategoryFilter.from(storageKey: CategoryFilter.uncategorized.storageKey), .uncategorized)
        XCTAssertEqual(CategoryFilter.from(storageKey: CategoryFilter.category("abc").storageKey), .category("abc"))
        XCTAssertEqual(CategoryFilter.from(storageKey: "nope"), .all)
    }
}

private func fakePNG(width: UInt32, height: UInt32) -> Data {
    var data = Data(count: 33)
    data[0] = 0x89
    data[1] = 0x50
    data[2] = 0x4E
    data[3] = 0x47
    data[4] = 0x0D
    data[5] = 0x0A
    data[6] = 0x1A
    data[7] = 0x0A
    data[11] = 13
    data[12] = 0x49
    data[13] = 0x48
    data[14] = 0x44
    data[15] = 0x52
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

final class PageSlotsTests: XCTestCase {
    func testSpreadSettlesOnLastPageOfSlot() {
        let slots = PageSlots(count: 20, perSlot: 2)
        XCTAssertEqual(slots.slotCount, 10)
        XCTAssertEqual(slots.settledPage(slot: 0), 1)
        XCTAssertEqual(slots.settledPage(slot: 9), 19)
        XCTAssertEqual(slots.slot(of: slots.settledPage(slot: 4)), 4)
    }

    func testOddCountClampsAndSinglePageIsIdentity() {
        XCTAssertEqual(PageSlots(count: 5, perSlot: 2).settledPage(slot: 2), 4)
        XCTAssertEqual(PageSlots(count: 5, perSlot: 1).settledPage(slot: 3), 3)
    }
}
