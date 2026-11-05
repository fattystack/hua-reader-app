#if DEBUG
import Foundation
import ReaderCore
import SwiftData

/// `-UITestExternalRepoFixture`: serves a fake repository at https://external.test/repo/ (a repo.json plus a gzip
/// protobuf index with three fake sources, one of them 18+), fake APKs (fixture.a signed with the repository's key,
/// fixture.b correctly signed with a different one) and starts with no repositories and the notice unseen.
final class ExternalRepoFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "external.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private static let repoJSON = #"{"index_v2":"index.pb","meta":{"name":"Fixture Repo","website":"https://external.test","signingKeyFingerprint":"\#((try? APKSignature.fingerprint(of: APKTestFixtures.a)) ?? "")"}}"#

    private static let index = "H4sIAAAAAAAA/+PiccusKCktSlUISi3IVxLnEs0oKSkottLXT60oSS3KS8zRK0ktLpFyMDA0MjYxNTO3sExMSk5JTSOVv4rtJCOXIxd/cGJuQU6qQnB+aVFyqoKjEGcaxH69RA0eIzZDPRM9QyMLRidxDkYhdLVSTKl5mEY4IYxIImSEkxRTWhGmEc4II5KRjGDGZoQzyBUAAjG9fTYBAAA="

    /// A second repository at /repo2/ for the language and 18+ tags: English, Japanese (rated mixed), English and
    /// Spanish (Multi), Korean, Arabic (tagged with its own code, AR) and an adult English source.
    private static let languageRepoJSON = #"{"index_v2":"index.pb","meta":{"name":"Language Fixture","website":"https://external.test","signingKeyFingerprint":"\#((try? APKSignature.fingerprint(of: APKTestFixtures.a)) ?? "")"}}"#

    private static let languageIndex = "H4sIAAAAAAAC/3WPzU4CMRSFQ0mIuSLgJAbtqnHlaggTF8Ydo7DwZ+WWzUWvw/zQmbSdhGfyDXw7CzSkJXF5e75+OQdGbyizFjMSi3xrWkW3Y7haG9Pox8mEtoaUxCo2pM1P77cLzzD4wE1TkZjLrMr1Ojr/PvxLYpJ3/aQ3je/jafLQSW/OOtFlCAuSnJGEBQxd8IINStLkaQr0NCzlVhOd0KJAzgqEJfRd8t5WJo8GR8lmdwd1xtYz9GlXxgbsNNA20JDChXt+rRWh9DqWdeC+tu5RwIqy5qysPcdM4Sr/9Byo/nUcWIGKM1TwdFw5+7L9vJW4uz1LN1i5p93KPxACMOboAQAA"

    override func startLoading() {
        guard let url = request.url else { return }
        let body: Data? = switch url.path {
        case "/repo/repo.json": Data(Self.repoJSON.utf8)
        case "/repo/index.pb": Data(base64Encoded: Self.index)
        case "/repo2/repo.json": Data(Self.languageRepoJSON.utf8)
        case "/repo2/index.pb": Data(base64Encoded: Self.languageIndex)
        case "/repo/apk/fixture.a-v1.4.12.apk": APKTestFixtures.a
        case "/repo/apk/fixture.b-v1.4.12.apk": APKTestFixtures.b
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
