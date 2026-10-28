#if DEBUG
import CryptoKit
import Foundation
import SwiftData

/// `-UITestExternalRepoFixture`: serves a fake repository at https://external.test/repo/ (a repo.json plus a gzip
/// protobuf index with three fake sources, one of them 18+), fake APKs (fixture.a signed with the repository's key,
/// fixture.b with a different one) and starts with no repositories and the notice unseen.
final class ExternalRepoFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "external.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private static let goodCert = Array("fixture repository certificate".utf8)
    private static let repoJSON = #"{"index_v2":"index.pb","meta":{"name":"Fixture Repo","website":"https://external.test","signingKeyFingerprint":"\#(SHA256.hash(data: goodCert).map { String(format: "%02x", $0) }.joined())"}}"#

    private static func le(_ v: UInt64, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> UInt64(8 * $0)) } }
    private static func pre(_ b: [UInt8]) -> [UInt8] { le(UInt64(b.count), 4) + b }

    /// A zip shell holding a v2 signing block whose first certificate is `cert`.
    private static func apk(cert: [UInt8]) -> Data {
        let signer = pre(pre(pre([1])) + pre(pre(cert)) + pre([])) + pre([2]) + pre([3])
        let value = pre(pre(signer))
        let pair = le(UInt64(value.count + 4), 8) + le(0x7109871a, 4) + value
        let size = UInt64(pair.count + 24)
        let block = le(size, 8) + pair + le(size, 8) + Array("APK Sig Block 42".utf8)
        let head = Array("PK\u{3}\u{4}".utf8) + [UInt8](repeating: 0, count: 30)
        let eocd = [0x50, 0x4b, 5, 6] + [UInt8](repeating: 0, count: 12) + le(UInt64(head.count + block.count), 4) + [0, 0]
        return Data(head + block + eocd)
    }
    private static let index = "H4sIAAAAAAAA/+PiccusKCktSlUISi3IVxLnEs0oKSkottLXT60oSS3KS8zRK0ktLpFyMDA0MjYxNTO3sExMSk5JTSOVv4rtJCOXIxd/cGJuQU6qQnB+aVFyqoKjEGcaxH69RA0eIzZDPRM9QyMLRidxDkYhdLVSTKl5mEY4IYxIImSEkxRTWhGmEc4II5KRjGDGZoQzyBUAAjG9fTYBAAA="

    override func startLoading() {
        guard let url = request.url else { return }
        let body: Data? = switch url.path {
        case "/repo/repo.json": Data(Self.repoJSON.utf8)
        case "/repo/index.pb": Data(base64Encoded: Self.index)
        case "/repo/apk/fixture.a-v1.4.12.apk": Self.apk(cert: Self.goodCert)
        case "/repo/apk/fixture.b-v1.4.12.apk": Self.apk(cert: Array("some other key".utf8))
        default: nil
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: body == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
}

enum ExternalRepoFixture {
    @MainActor
    static func applyIfRequested(to container: ModelContainer) {
        guard ProcessInfo.processInfo.arguments.contains("-UITestExternalRepoFixture") else { return }
        URLProtocol.registerClass(ExternalRepoFixtureProtocol.self)
        UserDefaults.standard.set(false, forKey: ExternalSources.noticeKey)
        UserDefaults.standard.set(false, forKey: ExternalSources.adultKey)
        try? container.mainContext.delete(model: ExternalRepoRecord.self)
        try? container.mainContext.delete(model: InstalledExtensionRecord.self)
        try? FileManager.default.removeItem(at: ExternalSources.root)
        UserDefaults.standard.set(0.0, forKey: ExternalSources.checkedKey)
        try? container.mainContext.save()
    }
}
#endif
