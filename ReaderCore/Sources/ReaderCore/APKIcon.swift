import Compression
import Foundation

/// Pulls the launcher icon out of an APK (a zip): the densest res/mipmap-*/ic_launcher.png.
public enum APKIcon {
    static let maxBytes = 2 << 20
    private static let densities = ["mdpi", "hdpi", "xhdpi", "xxhdpi", "xxxhdpi"]

    public static func extract(from apk: Data) -> Data? {
        let b = [UInt8](apk)
        guard let (eocd, cd) = try? APKSignature.endOfCentralDirectory(b) else { return nil }
        func le(_ pos: Int, _ n: Int) -> Int? {
            guard pos >= 0, pos + n <= b.count else { return nil }
            return (0..<n).reduce(0) { $0 | Int(b[pos + $1]) << (8 * $1) }
        }
        var best: (rank: Int, header: Int, method: Int, packed: Int, size: Int)?
        var pos = cd
        for _ in 0..<(le(eocd + 10, 2) ?? 0) {
            guard le(pos, 4) == 0x02014b50, let method = le(pos + 10, 2), let packed = le(pos + 20, 4), let size = le(pos + 24, 4),
                  let n = le(pos + 28, 2), let m = le(pos + 30, 2), let k = le(pos + 32, 2), let header = le(pos + 42, 4),
                  pos + 46 + n <= b.count else { return nil }
            let name = String(decoding: b[(pos + 46)..<(pos + 46 + n)], as: UTF8.self)
            pos += 46 + n + m + k
            guard name.hasSuffix("/ic_launcher.png"),
                  let rank = densities.firstIndex(where: { name.hasPrefix("res/mipmap-\($0)/") }) else { continue }
            if size <= maxBytes, rank >= (best?.rank ?? -1) { best = (rank, header, method, packed, size) }
        }
        guard let best, le(best.header, 4) == 0x04034b50, let n = le(best.header + 26, 2), let m = le(best.header + 28, 2) else { return nil }
        let start = best.header + 30 + n + m
        guard start + best.packed <= b.count else { return nil }
        let body = Array(b[start..<(start + best.packed)])
        if best.method == 0 { return Data(body) }
        guard best.method == 8 else { return nil }
        var out = [UInt8](repeating: 0, count: max(best.size, 1))
        let got = compression_decode_buffer(&out, out.count, body, body.count, nil, COMPRESSION_ZLIB)
        return got == best.size ? Data(out.prefix(got)) : nil
    }
}
