import CryptoKit
import Foundation

public enum APKSignatureError: LocalizedError, Equatable, Sendable {
    case malformed, unsigned, mismatch

    public var errorDescription: String? {
        switch self {
        case .malformed: "The downloaded file isn’t a valid package."
        case .unsigned: "The downloaded package isn’t signed."
        case .mismatch: "This source’s signing key doesn’t match the repository."
        }
    }
}

/// Reads the signing key of an APK (v2/v3 signing block) without running or unpacking anything.
public enum APKSignature {
    /// Lowercase SHA-256 hex of the first signer's certificate, the same value a repository publishes as its fingerprint.
    public static func fingerprint(of apk: Data) throws -> String {
        let b = [UInt8](apk)
        let cd = try centralDirectoryOffset(b)
        guard cd >= 32 else { throw APKSignatureError.unsigned }
        guard b[(cd - 16)..<cd].elementsEqual(Array("APK Sig Block 42".utf8)) else { throw APKSignatureError.unsigned }
        let size = try uint64(b, cd - 24)
        guard size >= 24, size <= UInt64(cd - 8) else { throw APKSignatureError.malformed }
        let start = cd - Int(size) - 8
        guard try uint64(b, start) == size else { throw APKSignatureError.malformed }
        var pos = start + 8
        let end = cd - 24
        var value: Range<Int>?
        while pos < end {
            let len = try uint64(b, pos)
            guard len >= 4, len <= UInt64(end - pos - 8) else { throw APKSignatureError.malformed }
            let id = try uint32(b, pos + 8)
            let body = (pos + 12)..<(pos + 8 + Int(len))
            if id == 0xf05368c0 { value = body; break }
            if id == 0x7109871a, value == nil { value = body }
            pos += 8 + Int(len)
        }
        guard let value else { throw APKSignatureError.unsigned }
        // signers > signer > signed data > certificates > first certificate
        let signers = try prefixed(b, value.lowerBound, value.upperBound)
        let signer = try prefixed(b, signers.lowerBound, signers.upperBound)
        let signed = try prefixed(b, signer.lowerBound, signer.upperBound)
        let digests = try prefixed(b, signed.lowerBound, signed.upperBound)
        let certs = try prefixed(b, digests.upperBound, signed.upperBound)
        let cert = try prefixed(b, certs.lowerBound, certs.upperBound)
        return SHA256.hash(data: b[cert]).map { String(format: "%02x", $0) }.joined()
    }

    /// Throws `.mismatch` unless the APK's signer matches `expected` (case-insensitive).
    public static func verify(_ apk: Data, matches expected: String) throws {
        let actual = try fingerprint(of: apk)
        guard actual == expected.filter(\.isHexDigit).lowercased() else { throw APKSignatureError.mismatch }
    }

    private static func centralDirectoryOffset(_ b: [UInt8]) throws -> Int {
        guard b.count >= 22 else { throw APKSignatureError.malformed }
        for i in stride(from: b.count - 22, through: max(0, b.count - 22 - 65535), by: -1)
        where b[i] == 0x50 && b[i + 1] == 0x4b && b[i + 2] == 5 && b[i + 3] == 6 {
            let offset = Int(try uint32(b, i + 16))
            guard offset <= i else { throw APKSignatureError.malformed }
            return offset
        }
        throw APKSignatureError.malformed
    }

    /// The range of a uint32-length-prefixed item starting at `pos`, which must fit before `limit`.
    private static func prefixed(_ b: [UInt8], _ pos: Int, _ limit: Int) throws -> Range<Int> {
        guard pos >= 0, pos + 4 <= limit, limit <= b.count else { throw APKSignatureError.malformed }
        let len = Int(try uint32(b, pos))
        guard len <= limit - pos - 4 else { throw APKSignatureError.malformed }
        return (pos + 4)..<(pos + 4 + len)
    }

    private static func uint32(_ b: [UInt8], _ pos: Int) throws -> UInt32 {
        guard pos >= 0, pos + 4 <= b.count else { throw APKSignatureError.malformed }
        return (0..<4).reduce(0) { $0 | UInt32(b[pos + $1]) << UInt32(8 * $1) }
    }

    private static func uint64(_ b: [UInt8], _ pos: Int) throws -> UInt64 {
        guard pos >= 0, pos + 8 <= b.count else { throw APKSignatureError.malformed }
        return (0..<8).reduce(0) { $0 | UInt64(b[pos + $1]) << UInt64(8 * $1) }
    }
}

public extension ExternalSource {
    /// Installed copy is older than the repository's.
    func isUpdate(over installedVersionCode: Int) -> Bool { installedVersionCode < versionCode }

    /// The APK link: a full URL from the index, else `apk/<file>` next to it.
    func apkURL(repoIndex: URL) -> URL? {
        if apk.hasPrefix("http") { return URL(string: apk) }
        return repoIndex.deletingLastPathComponent().appendingPathComponent("apk").appendingPathComponent(apkFilename)
    }

    var apkFilename: String {
        if !apk.isEmpty { return apk }
        let prefix = "eu.kanade.tachiyomi.extension."
        let base = packageName.hasPrefix(prefix) ? "tachiyomi-" + packageName.dropFirst(prefix.count) : packageName
        return "\(base)-v\(versionName).apk"
    }
}
