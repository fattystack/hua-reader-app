import CryptoKit
import Foundation
import Testing
@testable import ReaderCore

@Suite struct APKSignatureTests {
    /// Real apksigner v2 output (EC P-256 throwaway keys); `b` is the same zip signed by another key.
    static let a = [UInt8](APKTestFixtures.a)

    @Test func validSignedPackageVerifiesAndFingerprintDiffersPerKey() throws {
        let a = try APKSignature.fingerprint(of: APKTestFixtures.a)
        #expect(a.count == 64)
        try APKSignature.verify(APKTestFixtures.a, matches: a.uppercased())
        #expect(try APKSignature.fingerprint(of: APKTestFixtures.b) != a)
    }

    @Test func wrongFingerprintIsMismatch() throws {
        #expect(throws: APKSignatureError.mismatch) { try APKSignature.verify(APKTestFixtures.a, matches: String(repeating: "0", count: 64)) }
        #expect(throws: APKSignatureError.mismatch) { try APKSignature.verify(APKTestFixtures.a, matches: APKSignature.fingerprint(of: APKTestFixtures.b)) }
    }

    @Test func validBlockOnAlteredContentsIsRejected() {
        var bad = Self.a
        bad[Self.a.firstIndex(of: UInt8(ascii: "h"))!] = UInt8(ascii: "j")  // "hello fixture" -> "jello fixture"
        #expect(throws: APKSignatureError.tampered) { try APKSignature.verify(Data(bad), matches: "") }
    }

    @Test func flippedSignatureIsRejected() throws {
        // The signer's public key (SPKI, P-256) is the last item of the signer; the signature sits just before its length.
        let spki: [UInt8] = [0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01]
        let at = try #require(Self.a.indices.last { i in i + spki.count <= Self.a.count && Self.a[i..<(i + spki.count)].elementsEqual(spki) })
        var bad = Self.a
        bad[at - 5] ^= 0xff
        #expect(throws: APKSignatureError.tampered) { try APKSignature.verify(Data(bad), matches: "") }
    }

    @Test func unsignedAndGarbageThrow() throws {
        #expect(throws: APKSignatureError.self) { try APKSignature.fingerprint(of: Data()) }
        #expect(throws: APKSignatureError.self) { try APKSignature.fingerprint(of: Data(repeating: 0x41, count: 500)) }
        let plain = Data(Array("PK\u{3}\u{4}".utf8) + [UInt8](repeating: 0, count: 60) + [0x50, 0x4b, 5, 6] + [UInt8](repeating: 0, count: 18))
        #expect(throws: APKSignatureError.unsigned) { try APKSignature.fingerprint(of: plain) }
    }

    @Test func everyTruncationAndCorruptionThrowsNeverCrashes() {
        for n in 0..<Self.a.count where n % 7 == 0 { _ = try? APKSignature.fingerprint(of: Data(Self.a.prefix(n))) }
        for i in stride(from: 0, to: Self.a.count, by: 5) {
            var bad = Self.a
            bad[i] = 0xff
            _ = try? APKSignature.fingerprint(of: Data(bad))
        }
        #expect(throws: APKSignatureError.self) { try APKSignature.fingerprint(of: Data(Self.a.prefix(Self.a.count - 30))) }
    }

    @Test func pairRegionShorterThanAHeaderThrows() {
        // Block size 28 leaves 4 bytes for pairs: not enough for a length and an id.
        func le(_ v: UInt64, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * UInt64($0))) } }
        let block = le(28, 8) + [0, 0, 0, 0] + le(28, 8) + Array("APK Sig Block 42".utf8)
        let eocd: [UInt8] = [0x50, 0x4b, 5, 6] + [UInt8](repeating: 0, count: 12) + le(UInt64(block.count), 4) + [0, 0]
        #expect(throws: APKSignatureError.malformed) { try APKSignature.fingerprint(of: Data(block + eocd)) }
    }

    @Test func updateDetectionAndApkURL() {
        let s = ExternalSource(name: "A", packageName: "eu.kanade.tachiyomi.extension.en.foo", languages: ["en"], versionCode: 5, versionName: "1.4.5", nsfw: false, sourceCount: 1)
        #expect(s.isUpdate(over: 4) && !s.isUpdate(over: 5) && !s.isUpdate(over: 6))
        let index = URL(string: "https://x.test/repo/index.min.json")!
        #expect(s.apkURL(repoIndex: index)?.absoluteString == "https://x.test/repo/apk/tachiyomi-en.foo-v1.4.5.apk")
        #expect(ExternalSource.iconURL(s.packageName, repoIndex: index).absoluteString == "https://x.test/repo/icon/eu.kanade.tachiyomi.extension.en.foo.png")
        var full = s
        full.apk = "https://cdn.test/a.apk"
        #expect(full.apkURL(repoIndex: index)?.absoluteString == "https://cdn.test/a.apk")
        full.apk = "http://cdn.test/a.apk"
        #expect(full.apkURL(repoIndex: index) == nil)
        full.apk = "ftp://cdn.test/a.apk"
        #expect(full.apkURL(repoIndex: index) == nil)
        #expect(s.apkURL(repoIndex: URL(string: "http://x.test/repo/index.min.json")!)?.absoluteString == "http://x.test/repo/apk/tachiyomi-en.foo-v1.4.5.apk")
    }
}
