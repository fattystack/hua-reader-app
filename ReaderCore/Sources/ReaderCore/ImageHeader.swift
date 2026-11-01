import Foundation

public struct PixelSize: Equatable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// Pixel size from an image header, without decoding the bitmap.
/// Returns nil for formats this parser doesn't know (including HEIC and AVIF).
public enum ImageHeader {
    public static func pixelSize(of data: Data) -> PixelSize? {
        if data.count < 24 { return nil }
        let bytes = [UInt8](data)

        if bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 {
            return PixelSize(width: intBE(bytes, 16), height: intBE(bytes, 20))
        }

        if bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 {
            return PixelSize(width: intLE16(bytes, 6), height: intLE16(bytes, 8))
        }

        if bytes[0] == 0x42 && bytes[1] == 0x4D && bytes.count >= 26 {
            return PixelSize(
                width: abs(intLE32(bytes, 18)),
                height: abs(intLE32(bytes, 22))
            )
        }

        if bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46
            && bytes.count >= 30
            && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50
        {
            let chunk = String(bytes: bytes[12..<16], encoding: .ascii) ?? ""
            if chunk == "VP8 " {
                return PixelSize(
                    width: intLE16(bytes, 26) & 0x3FFF,
                    height: intLE16(bytes, 28) & 0x3FFF
                )
            }
            if chunk == "VP8L" {
                let bits = uintLE32(bytes, 21)
                return PixelSize(
                    width: Int(bits & 0x3FFF) + 1,
                    height: Int((bits >> 14) & 0x3FFF) + 1
                )
            }
            if chunk == "VP8X" {
                // `+` and `|` share a precedence level, so the +1 has to stay outside the OR.
                let width = 1 + (Int(bytes[24]) | (Int(bytes[25]) << 8) | (Int(bytes[26]) << 16))
                let height = 1 + (Int(bytes[27]) | (Int(bytes[28]) << 8) | (Int(bytes[29]) << 16))
                return PixelSize(width: width, height: height)
            }
            return nil
        }

        if bytes[0] == 0xFF && bytes[1] == 0xD8 {
            var position = 2
            while position + 9 < bytes.count {
                if bytes[position] != 0xFF {
                    position += 1
                    continue
                }
                let marker = bytes[position + 1]
                if marker == 0xFF {
                    position += 1
                    continue
                }
                if marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7) {
                    position += 2
                    continue
                }
                let length = intBE16(bytes, position + 2)
                if length < 2 { return nil }
                let isSOF = marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC
                if isSOF {
                    return PixelSize(width: intBE16(bytes, position + 7), height: intBE16(bytes, position + 5))
                }
                let next = position + 2 + length
                if next <= position || next > bytes.count { return nil }
                position = next
            }
        }

        return nil
    }

    /// The file extension for the image format the bytes start with, for images fetched without a name; nil when unknown.
    public static func fileExtension(of data: Data) -> String? {
        guard data.count >= 12 else { return nil }
        let b = [UInt8](data.prefix(12))
        if b[0] == 0xFF, b[1] == 0xD8 { return "jpg" }
        if b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return "png" }
        if b[0] == 0x47, b[1] == 0x49, b[2] == 0x46 { return "gif" }
        if b[0] == 0x42, b[1] == 0x4D { return "bmp" }
        if b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46, b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 { return "webp" }
        if b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70 {
            let brand = String(bytes: b[8..<12], encoding: .ascii) ?? ""
            if brand.hasPrefix("avi") { return "avif" }
            if brand.hasPrefix("hei") || brand.hasPrefix("mif") { return "heic" }
        }
        return nil
    }

    /// Reads only the front of the file. Enough for PNG, GIF, BMP, WebP and typical JPEG headers.
    /// The first 64 KB nearly always holds the size; only a JPEG with a large EXIF block before its frame header
    /// needs more, read up to `maxBytes`. Readers size every cached page this way, so most files cost one small read.
    public static func pixelSize(at url: URL, maxBytes: Int = 2_000_000) -> PixelSize? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let first = min(65_536, maxBytes)
        let head = handle.readData(ofLength: first)
        if let size = pixelSize(of: head) { return size }
        guard head.count == first, maxBytes > first else { return nil }
        return pixelSize(of: head + handle.readData(ofLength: maxBytes - first))
    }

    private static func intBE(_ bytes: [UInt8], _ offset: Int) -> Int {
        Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
    }

    private static func intBE16(_ bytes: [UInt8], _ offset: Int) -> Int {
        Int(bytes[offset]) << 8 | Int(bytes[offset + 1])
    }

    private static func intLE16(_ bytes: [UInt8], _ offset: Int) -> Int {
        Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
    }

    private static func uintLE32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }

    private static func intLE32(_ bytes: [UInt8], _ offset: Int) -> Int {
        Int(Int32(bitPattern: uintLE32(bytes, offset)))
    }
}
