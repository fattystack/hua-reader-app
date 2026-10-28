import Foundation
import ReaderCore
import SwiftData

enum ExternalInstallError: LocalizedError {
    case download

    var errorDescription: String? { "Couldn’t download this source. Check your connection and try again." }
}

extension ExternalSources {
    static let checkedKey = "externalSourcesUpdateCheckedAt"
    static let checkInterval: TimeInterval = 12 * 3600

    static var root: URL { URL.applicationSupportDirectory.appending(path: "ExternalSources", directoryHint: .isDirectory) }

    /// Downloads (20 s limit), checks the signing key against the repository's, then writes the APK atomically.
    nonisolated static func download(_ source: ExternalSource, repoURL: URL, fingerprint: String) async throws {
        // The package name comes from the repository and becomes a folder name, so allow only a Java package name.
        guard source.packageName.wholeMatch(of: /[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*/) != nil,
              let link = source.apkURL(repoIndex: repoURL) else { throw ExternalInstallError.download }
        var request = URLRequest(url: link)
        request.timeoutInterval = 20
        let data: Data
        do {
            let (body, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            data = body
        } catch { throw ExternalInstallError.download }
        try APKSignature.verify(data, matches: fingerprint)
        var folder = root
        try FileManager.default.createDirectory(at: folder.appending(path: source.packageName), withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        folder.append(path: source.packageName, directoryHint: .isDirectory)
        try folder.setResourceValues(values)
        try data.write(to: folder.appending(path: "\(source.packageName).apk"), options: .atomic)
    }

    @MainActor
    static func install(_ source: ExternalSource, from repo: ExternalRepoRecord, in context: ModelContext) async throws {
        guard let url = URL(string: repo.url) else { throw ExternalInstallError.download }
        try await download(source, repoURL: url, fingerprint: repo.fingerprint)
        let pkg = source.packageName
        let existing = try context.fetch(FetchDescriptor<InstalledExtensionRecord>(predicate: #Predicate { $0.pkg == pkg })).first
        let record = existing ?? InstalledExtensionRecord(pkg: pkg)
        if existing == nil { context.insert(record) }
        record.apply(source, repoURL: repo.url)
        try context.save()
    }

    @MainActor
    static func uninstall(_ record: InstalledExtensionRecord, in context: ModelContext) {
        try? FileManager.default.removeItem(at: root.appending(path: record.pkg))
        context.delete(record)
        try? context.save()
    }

    /// Flags installed packages the repository now lists at a higher version.
    @MainActor
    static func noteUpdates(from repo: ExternalRepo, in context: ModelContext) {
        let url = repo.url.absoluteString
        let records = (try? context.fetch(FetchDescriptor<InstalledExtensionRecord>())) ?? []
        for record in records where record.repoURL == url {
            let newer = repo.sources.first { $0.packageName == record.pkg }.flatMap { $0.isUpdate(over: record.versionCode) ? $0 : nil }
            record.updateVersionCode = newer?.versionCode ?? 0
            record.updateVersionName = newer?.versionName ?? ""
        }
        try? context.save()
    }

    /// On foreground, at most every 12 hours. Only flags updates; nothing installs by itself.
    @MainActor
    static func checkForUpdates(in context: ModelContext) async {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Privacy.downloadedOnlyKey),
              Date.now.timeIntervalSince1970 - defaults.double(forKey: checkedKey) > checkInterval,
              let records = try? context.fetch(FetchDescriptor<InstalledExtensionRecord>()), !records.isEmpty else { return }
        defaults.set(Date.now.timeIntervalSince1970, forKey: checkedKey)
        for url in Set(records.map(\.repoURL)).compactMap({ URL(string: $0) }) {
            if let repo = try? await load(url) { noteUpdates(from: repo, in: context) }
        }
    }
}
