import Foundation
import ReaderCore
import SwiftData

enum ExternalInstallError: LocalizedError, Equatable {
    case download, otherRepository, keyChanged, repositoryRemoved

    var errorDescription: String? {
        switch self {
        case .download: "Couldn’t download this source. Check your connection and try again."
        case .otherRepository: "This source is installed from another repository or signing key. Uninstall it first to switch."
        case .keyChanged: "This repository’s signing key changed. Remove and add the repository again to trust the new key."
        case .repositoryRemoved: "The repository this source came from was removed. Add it again to update the source."
        }
    }
}

extension ExternalSources {
    static let checkedKey = "externalSourcesUpdateCheckedAt"
    static let checkInterval: TimeInterval = 12 * 3600
    static let maxAPKBytes = 20 * 1024 * 1024
    static let downloadTimeLimit: TimeInterval = 60

    static var root: URL { URL.applicationSupportDirectory.appending(path: "ExternalSources", directoryHint: .isDirectory) }

    /// Downloads (20 MB and 60 s limits), checks the signing key against the repository's, then writes the APK atomically.
    nonisolated static func download(_ source: ExternalSource, repoURL: URL, fingerprint: String) async throws {
        // The package name comes from the repository and becomes a folder name, so allow only a Java package name.
        guard source.packageName.wholeMatch(of: /[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*/) != nil,
              let link = source.apkURL(repoIndex: repoURL) else { throw ExternalInstallError.download }
        var request = URLRequest(url: link)
        request.timeoutInterval = 20
        let data: Data
        do {
            // shortcut: byte-at-a-time stream, fine for source packages (~1 MB); chunk it if they grow.
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  response.expectedContentLength <= Int64(maxAPKBytes) else { throw URLError(.badServerResponse) }
            let deadline = Date.now.addingTimeInterval(downloadTimeLimit)
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                guard body.count <= maxAPKBytes, Date.now < deadline else { throw URLError(.dataLengthExceedsMaximum) }
            }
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
        InstalledFileCheck.forget()
        if let png = APKIcon.extract(from: data) { try? png.write(to: folder.appending(path: "icon.png"), options: .atomic) }
    }

    @MainActor
    static func install(_ source: ExternalSource, from repo: ExternalRepoRecord, in context: ModelContext) async throws {
        // Read before the download: the repository can be removed while the APK downloads.
        let repoURL = repo.url
        let fingerprint = repo.fingerprint
        guard let url = URL(string: repoURL) else { throw ExternalInstallError.download }
        guard !repo.signingKeyChanged else { throw ExternalInstallError.keyChanged }
        let pkg = source.packageName
        let installed = FetchDescriptor<InstalledExtensionRecord>(predicate: #Predicate { $0.pkg == pkg })
        let existing = try context.fetch(installed).first
        // A record without its APK (after a device restore) counts as not installed.
        if let existing, existing.hasFile, !existing.isFrom(repoURL: repoURL, fingerprint: fingerprint) { throw ExternalInstallError.otherRepository }
        try await download(source, repoURL: url, fingerprint: fingerprint)
        // Fetched again: the old record may have been uninstalled while the APK downloaded.
        let current = try context.fetch(installed).first
        let record = current ?? InstalledExtensionRecord(pkg: pkg)
        if current == nil { context.insert(record) }
        record.apply(source, repoURL: repoURL, fingerprint: fingerprint)
        try context.save()
        await ExternalSourceRegistry.shared.forget(pkg)
    }

    /// The Update button on an installed source. The repository is read again first, so a flag left from an earlier check
    /// never installs a build the repository no longer lists; a source that turns out to be current only loses its flag.
    /// The same signing-key checks as an install apply.
    /// Takes the package name, not the record: Update all queues several, and one uninstalled while it waits is a
    /// deleted model by its turn. A source no longer installed is skipped.
    @MainActor
    static func update(pkg: String, in context: ModelContext) async throws {
        let installed = try context.fetch(FetchDescriptor<InstalledExtensionRecord>(predicate: #Predicate { $0.pkg == pkg }))
        guard let record = installed.first else { return }
        // Read before any wait: the record can be uninstalled while the repository loads.
        let repoURL = record.repoURL
        let installedVersion = record.versionCode
        let repos = FetchDescriptor<ExternalRepoRecord>(predicate: #Predicate { $0.url == repoURL })
        guard let listed = try context.fetch(repos).first(where: { !$0.isNovelPlugins }), let url = URL(string: listed.url) else {
            throw ExternalInstallError.repositoryRemoved
        }
        let fresh = try await load(url)
        // Fetched again: the repository may have been removed while its listing loaded.
        guard let repo = try context.fetch(repos).first(where: { !$0.isNovelPlugins }) else { throw ExternalInstallError.repositoryRemoved }
        repo.apply(fresh)
        guard let source = fresh.sources.first(where: { $0.packageName == pkg }), source.isUpdate(over: installedVersion) else {
            noteUpdates(from: fresh, in: context)
            return
        }
        try await install(source, from: repo, in: context)
    }

    /// Drops records whose APK is missing, as after a device restore (APKs are excluded from backups).
    @MainActor
    static func pruneMissing(_ records: [InstalledExtensionRecord], in context: ModelContext) {
        let missing = records.filter { !$0.hasFile }
        for record in missing { context.delete(record) }
        if !missing.isEmpty { try? context.save() }
    }

    @MainActor
    static func uninstall(_ record: InstalledExtensionRecord, in context: ModelContext) {
        try? FileManager.default.removeItem(at: root.appending(path: record.pkg))
        InstalledFileCheck.forget()
        let pkg = record.pkg
        context.delete(record)
        try? context.save()
        Task { await ExternalSourceRegistry.shared.forget(pkg) }
    }

    /// Flags installed packages the repository now lists at a higher version, and refreshes their 18+ rating
    /// (the mixed one starts at false for installs from before it was recorded).
    @MainActor
    static func noteUpdates(from repo: ExternalRepo, in context: ModelContext) {
        let url = repo.url.absoluteString
        let records = (try? context.fetch(FetchDescriptor<InstalledExtensionRecord>())) ?? []
        for record in records where record.repoURL == url {
            let listed = repo.sources.first { $0.packageName == record.pkg }
            if let listed {
                if record.mixedContent != listed.mixedContent { record.mixedContent = listed.mixedContent }
                if record.nsfw != listed.nsfw { record.nsfw = listed.nsfw }
            }
            let newer = listed.flatMap { $0.isUpdate(over: record.versionCode) ? $0 : nil }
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
