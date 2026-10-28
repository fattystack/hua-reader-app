import CryptoKit
import Foundation
import Security

public enum APKSignatureError: LocalizedError, Equatable, Sendable {
    case malformed, unsigned, mismatch, tampered

    public var errorDescription: String? {
        switch self {
        case .malformed: "The downloaded file isn’t a valid package."
        case .unsigned: "The downloaded package isn’t signed."
        case .mismatch: "This source’s signing key doesn’t match the repository."
        case .tampered: "The downloaded package’s signature doesn’t check out."
        }
    }
}

/// Verifies an APK's v2/v3 signature scheme (signature over the signed data, certificate key, whole-file content digest)
/// without running or unpacking anything.
public enum APKSignature {
    /// Supported signature algorithms: id -> (Security algorithm, SHA-512?). Verity (0x0421...) and DSA are ignored.
    private static let algorithms: [UInt32: (SecKeyAlgorithm, Bool)] = [
        0x0101: (.rsaSignatureMessagePSSSHA256, false), 0x0102: (.rsaSignatureMessagePSSSHA512, true),
        0x0103: (.rsaSignatureMessagePKCS1v15SHA256, false), 0x0104: (.rsaSignatureMessagePKCS1v15SHA512, true),
        0x0201: (.ecdsaSignatureMessageX962SHA256, false), 0x0202: (.ecdsaSignatureMessageX962SHA512, true),
    ]
    private static let chunkSize = 1 << 20

    /// Fully verifies the first signer, then returns the lowercase SHA-256 hex of its first certificate, the same value
    /// a repository publishes as its fingerprint.
    public static func fingerprint(of apk: Data) throws -> String {
        let b = [UInt8](apk)
        let (eocd, cd) = try endOfCentralDirectory(b)
        guard cd >= 32 else { throw APKSignatureError.unsigned }
        guard b[(cd - 16)..<cd].elementsEqual(Array("APK Sig Block 42".utf8)) else { throw APKSignatureError.unsigned }
        let size = try uint64(b, cd - 24)
        guard size >= 24, size <= UInt64(cd - 8) else { throw APKSignatureError.malformed }
        let start = cd - Int(size) - 8
        guard try uint64(b, start) == size else { throw APKSignatureError.malformed }
        var pos = start + 8
        let end = cd - 24
        var value: Range<Int>?
        var isV3 = false
        while pos < end {
            guard end - pos >= 12 else { throw APKSignatureError.malformed }
            let len = try uint64(b, pos)
            guard len >= 4, len <= UInt64(end - pos - 8) else { throw APKSignatureError.malformed }
            let id = try uint32(b, pos + 8)
            let body = (pos + 12)..<(pos + 8 + Int(len))
            if id == 0xf05368c0 { value = body; isV3 = true; break }
            if id == 0x7109871a, value == nil { value = body }
            pos += 8 + Int(len)
        }
        guard let value else { throw APKSignatureError.unsigned }
        // signers > first signer > (signed data, [v3: minSdk, maxSdk], signatures, public key)
        let signers = try prefixed(b, value.lowerBound, value.upperBound)
        let signer = try prefixed(b, signers.lowerBound, signers.upperBound)
        let signed = try prefixed(b, signer.lowerBound, signer.upperBound)
        let sigsAt = signed.upperBound + (isV3 ? 8 : 0)
        let signatures = try prefixed(b, sigsAt, signer.upperBound)
        let publicKey = try prefixed(b, signatures.upperBound, signer.upperBound)
        // signed data > digests, certificates
        let digests = try prefixed(b, signed.lowerBound, signed.upperBound)
        let certs = try prefixed(b, digests.upperBound, signed.upperBound)
        let cert = try prefixed(b, certs.lowerBound, certs.upperBound)

        var signedDigests: [UInt32: Range<Int>] = [:]
        for item in try sequence(b, digests) {
            signedDigests[try uint32(b, item.lowerBound)] = try prefixed(b, item.lowerBound + 4, item.upperBound)
        }
        // The first signature with an algorithm we support must verify and have a matching signed digest.
        var chosen: (id: UInt32, algorithm: SecKeyAlgorithm, sha512: Bool, signature: Range<Int>)?
        for item in try sequence(b, signatures) {
            let id = try uint32(b, item.lowerBound)
            if let a = algorithms[id], signedDigests[id] != nil {
                chosen = (id, a.0, a.1, try prefixed(b, item.lowerBound + 4, item.upperBound))
                break
            }
        }
        guard let chosen else { throw APKSignatureError.unsigned }

        // The signer's key must be the certificate's key. shortcut: byte containment of the key's DER in the
        // certificate's DER, not a parsed comparison; fine because an attacker can't craft a cert around a key they
        // don't hold, and the signature is checked with the certificate's own key below.
        guard let certificate = SecCertificateCreateWithData(nil, Data(b[cert]) as CFData),
              let key = SecCertificateCopyKey(certificate) else { throw APKSignatureError.malformed }
        guard !publicKey.isEmpty, contains(b[cert], b[publicKey]) else { throw APKSignatureError.tampered }
        guard SecKeyVerifySignature(key, chosen.algorithm, Data(b[signed]) as CFData, Data(b[chosen.signature]) as CFData, nil)
        else { throw APKSignatureError.tampered }

        let expected = b[signedDigests[chosen.id]!]
        let actual = chosen.sha512
            ? contentDigest(SHA512.self, b, blockStart: start, cd: cd, eocd: eocd)
            : contentDigest(SHA256.self, b, blockStart: start, cd: cd, eocd: eocd)
        guard expected.elementsEqual(actual) else { throw APKSignatureError.tampered }
        return SHA256.hash(data: b[cert]).map { String(format: "%02x", $0) }.joined()
    }

    /// Throws `.mismatch` unless the APK's signer matches `expected` (case-insensitive); other errors if it isn't validly signed.
    public static func verify(_ apk: Data, matches expected: String) throws {
        let actual = try fingerprint(of: apk)
        guard actual == expected.filter(\.isHexDigit).lowercased() else { throw APKSignatureError.mismatch }
    }

    /// Chunked digest over [0, blockStart), the central directory and the EOCD with its CD offset set to blockStart.
    private static func contentDigest<H: HashFunction>(_: H.Type, _ b: [UInt8], blockStart: Int, cd: Int, eocd: Int) -> [UInt8] {
        var tail = Array(b[eocd...])
        tail.replaceSubrange(16..<20, with: (0..<4).map { UInt8(truncatingIfNeeded: blockStart >> (8 * $0)) })
        var chunks: [UInt8] = []
        var count: UInt32 = 0
        for section in [b[0..<blockStart], b[cd..<eocd], tail[...]] {
            for from in stride(from: section.startIndex, to: section.endIndex, by: chunkSize) {
                let chunk = section[from..<min(from + chunkSize, section.endIndex)]
                var h = H()
                h.update(data: [0xa5] + le32(UInt32(chunk.count)))
                h.update(data: chunk)
                chunks += h.finalize()
                count += 1
            }
        }
        var top = H()
        top.update(data: [0x5a] + le32(count))
        top.update(data: chunks)
        return Array(top.finalize())
    }

    private static func le32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> UInt32(8 * $0)) } }

    private static func contains(_ haystack: ArraySlice<UInt8>, _ needle: ArraySlice<UInt8>) -> Bool {
        guard haystack.count >= needle.count else { return false }
        return (haystack.startIndex...(haystack.endIndex - needle.count)).contains { haystack[$0..<($0 + needle.count)].elementsEqual(needle) }
    }

    /// The items of a run of uint32-length-prefixed items filling `range`.
    private static func sequence(_ b: [UInt8], _ range: Range<Int>) throws -> [Range<Int>] {
        var items: [Range<Int>] = []
        var pos = range.lowerBound
        while pos < range.upperBound {
            let item = try prefixed(b, pos, range.upperBound)
            items.append(item)
            pos = item.upperBound
        }
        return items
    }

    private static func endOfCentralDirectory(_ b: [UInt8]) throws -> (eocd: Int, cd: Int) {
        guard b.count >= 22 else { throw APKSignatureError.malformed }
        for i in stride(from: b.count - 22, through: max(0, b.count - 22 - 65535), by: -1)
        where b[i] == 0x50 && b[i + 1] == 0x4b && b[i + 2] == 5 && b[i + 3] == 6 {
            let offset = Int(try uint32(b, i + 16))
            guard offset <= i else { throw APKSignatureError.malformed }
            return (i, offset)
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
        if apk.contains("://") {
            guard let link = URL(string: apk), link.scheme?.lowercased() == "https" else { return nil }
            return link
        }
        return repoIndex.deletingLastPathComponent().appendingPathComponent("apk").appendingPathComponent(apkFilename)
    }

    var apkFilename: String {
        if !apk.isEmpty { return apk }
        let prefix = "eu.kanade.tachiyomi.extension."
        let base = packageName.hasPrefix(prefix) ? "tachiyomi-" + packageName.dropFirst(prefix.count) : packageName
        return "\(base)-v\(versionName).apk"
    }
}
