import CryptoKit
import Foundation
import Testing
@testable import ReaderCore

@Suite struct APKSignatureTests {
    static func le(_ v: UInt64, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> UInt64(8 * $0)) } }
    static func pre(_ b: [UInt8]) -> [UInt8] { le(UInt64(b.count), 4) + b }

    /// A minimal zip shell with a hand-built signing block (one signer, one certificate).
    static func apk(cert: [UInt8], id: UInt32 = 0x7109871a) -> Data {
        let signedData = pre(pre([1, 2, 3])) + pre(pre(cert)) + pre([])
        let signer = pre(signedData) + pre([9, 9]) + pre([8, 8])
        let value = pre(pre(signer))
        let pair = le(UInt64(value.count + 4), 8) + le(UInt64(id), 4) + value
        let size = UInt64(pair.count + 24)
        let block = le(size, 8) + pair + le(size, 8) + Array("APK Sig Block 42".utf8)
        let cd = Array("PK\u{1}\u{2}".utf8) + [UInt8](repeating: 0, count: 42)
        let head = Array("PK\u{3}\u{4}".utf8) + [UInt8](repeating: 7, count: 30)
        let eocd = [0x50, 0x4b, 5, 6] + [UInt8](repeating: 0, count: 12) + le(UInt64(head.count + block.count), 4) + [0, 0]
        return Data(head + block + cd + eocd)
    }
    static let cert: [UInt8] = Array("fake certificate bytes".utf8)
    static let hash = SHA256.hash(data: cert).map { String(format: "%02x", $0) }.joined()

    @Test func fingerprintIsCertSHA256() throws {
        #expect(try APKSignature.fingerprint(of: Self.apk(cert: Self.cert)) == Self.hash)
        #expect(try APKSignature.fingerprint(of: Self.apk(cert: Self.cert, id: 0xf05368c0)) == Self.hash)
    }

    @Test func mismatchIsRefused() throws {
        let apk = Self.apk(cert: Self.cert)
        try APKSignature.verify(apk, matches: Self.hash.uppercased())
        #expect(throws: APKSignatureError.mismatch) { try APKSignature.verify(apk, matches: String(repeating: "0", count: 64)) }
        #expect(throws: APKSignatureError.mismatch) { try APKSignature.verify(Self.apk(cert: [1]), matches: Self.hash) }
    }

    @Test func unsignedAndGarbageThrow() throws {
        #expect(throws: APKSignatureError.self) { try APKSignature.fingerprint(of: Data()) }
        #expect(throws: APKSignatureError.self) { try APKSignature.fingerprint(of: Data(repeating: 0x41, count: 500)) }
        let plain = Data(Array("PK\u{3}\u{4}".utf8) + [UInt8](repeating: 0, count: 60) + [0x50, 0x4b, 5, 6] + [UInt8](repeating: 0, count: 18))
        #expect(throws: APKSignatureError.unsigned) { try APKSignature.fingerprint(of: plain) }
    }

    @Test func everyTruncationAndCorruptionThrowsNeverCrashes() {
        let good = [UInt8](Self.apk(cert: Self.cert))
        for n in 0..<good.count { _ = try? APKSignature.fingerprint(of: Data(good.prefix(n))) }
        // Corrupt each byte in the signing block region; must return or throw, never trap.
        for i in 0..<good.count {
            var bad = good
            bad[i] = 0xff
            _ = try? APKSignature.fingerprint(of: Data(bad))
        }
        #expect(throws: APKSignatureError.self) { try APKSignature.fingerprint(of: Data(good.prefix(good.count - 30))) }
    }

    @Test func updateDetectionAndApkURL() {
        let s = ExternalSource(name: "A", packageName: "eu.kanade.tachiyomi.extension.en.foo", languages: ["en"], versionCode: 5, versionName: "1.4.5", nsfw: false, sourceCount: 1)
        #expect(s.isUpdate(over: 4) && !s.isUpdate(over: 5) && !s.isUpdate(over: 6))
        let index = URL(string: "https://x.test/repo/index.min.json")!
        #expect(s.apkURL(repoIndex: index)?.absoluteString == "https://x.test/repo/apk/tachiyomi-en.foo-v1.4.5.apk")
        var full = s
        full.apk = "https://cdn.test/a.apk"
        #expect(full.apkURL(repoIndex: index)?.absoluteString == "https://cdn.test/a.apk")
    }
}
