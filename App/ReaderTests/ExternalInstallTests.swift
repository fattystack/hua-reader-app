@testable import Reader
import ReaderCore
import SwiftData
import XCTest

@MainActor
final class ExternalInstallTests: XCTestCase {
    private let source = ExternalSource(name: "Foo", packageName: "eu.kanade.tachiyomi.extension.en.installtest", languages: ["en"], versionCode: 99, versionName: "9.9", nsfw: false, sourceCount: 1)

    private func repo(_ url: String, key: String) -> ExternalRepoRecord {
        ExternalRepoRecord(backup: BackupExternalRepo(url: url, name: url, website: "", fingerprint: key, addedAt: .now))
    }

    private func writeAPK(_ pkg: String) throws {
        let folder = ExternalSources.root.appending(path: pkg)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appending(path: "\(pkg).apk"))
    }

    func testPackageFromAnotherRepositoryOrKeyCannotBeReplacedAndMissingFileCountsAsNotInstalled() async throws {
        let context = ModelContext(try ModelContainer(for: InstalledExtensionRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        let a = repo("https://a.test/repo/index.min.json", key: "AA")
        let record = InstalledExtensionRecord(pkg: source.packageName)
        record.apply(source, repoURL: a.url, fingerprint: a.fingerprint)
        context.insert(record)
        try writeAPK(source.packageName)
        defer { try? FileManager.default.removeItem(at: ExternalSources.root.appending(path: source.packageName)) }

        XCTAssertTrue(record.isFrom(repoURL: a.url, fingerprint: "aa"))
        XCTAssertFalse(record.isFrom(repoURL: "https://b.test/repo/index.min.json", fingerprint: "AA"))
        XCTAssertFalse(record.isFrom(repoURL: a.url, fingerprint: "BB"))

        for other in [repo("https://b.test/repo/index.min.json", key: "AA"), repo(a.url, key: "BB")] {
            do {
                try await ExternalSources.install(source, from: other, in: context)
                XCTFail("installed over another repository or key")
            } catch { XCTAssertEqual(error as? ExternalInstallError, .otherRepository) }
        }

        try FileManager.default.removeItem(at: ExternalSources.root.appending(path: source.packageName))
        InstalledFileCheck.forget()
        XCTAssertFalse(record.hasFile)
        ExternalSources.pruneMissing([record], in: context)
        XCTAssertTrue(try context.fetch(FetchDescriptor<InstalledExtensionRecord>()).isEmpty)
    }

    func testRepositoryKeyIsPinnedAtAddAndAChangedKeyBlocksInstalls() async throws {
        let context = ModelContext(try ModelContainer(for: InstalledExtensionRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        let url = URL(string: "https://a.test/repo/index.min.json")!
        let added = repo(url.absoluteString, key: "AA")
        added.apply(ExternalRepo(url: url, name: "A", website: "", fingerprint: "aa", sources: []))
        XCTAssertFalse(added.signingKeyChanged)

        added.apply(ExternalRepo(url: url, name: "A", website: "", fingerprint: "EVIL", sources: []))
        XCTAssertEqual(added.fingerprint, "AA")
        XCTAssertTrue(added.signingKeyChanged)
        do {
            try await ExternalSources.install(source, from: added, in: context)
            XCTFail("installed with a changed key")
        } catch { XCTAssertEqual(error as? ExternalInstallError, .keyChanged) }
    }
}
