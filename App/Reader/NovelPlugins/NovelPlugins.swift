import Foundation
import ReaderCore
import SwiftData

/// Novel plugins (LNReader format): repositories, installed scripts, and their files on disk.
/// Everything here is behind More > Labs > Light novels.
enum NovelPlugins {
    /// `SavedSeries.externalPkg` for a novel from a plugin is this prefix plus the plugin id.
    static let packagePrefix = "lnreader:"

    static var root: URL { URL.applicationSupportDirectory.appending(path: "NovelPlugins", directoryHint: .isDirectory) }

    /// The plugin's folder. Callers pass only ids `NovelPluginRepo.isValidID` accepts.
    static func folder(_ pluginID: String) -> URL { root.appending(path: pluginID, directoryHint: .isDirectory) }
    static func codeURL(_ pluginID: String) -> URL { folder(pluginID).appending(path: "index.js") }
    static func storageURL(_ pluginID: String) -> URL { folder(pluginID).appending(path: "storage.json") }
    static func descriptorURL(_ pluginID: String) -> URL { folder(pluginID).appending(path: "descriptor.json") }

    /// What the plugin said about itself when its script last loaded (its name, site, and the headers covers need), so
    /// covers and a saved novel's page don't start the plugin's web view just to ask. Nil before its first load.
    static func savedDescriptor(_ pluginID: String) -> NovelPluginDescriptor? {
        guard NovelPluginRepo.isValidID(pluginID), let data = try? Data(contentsOf: descriptorURL(pluginID)) else { return nil }
        return try? JSONDecoder().decode(NovelPluginDescriptor.self, from: data)
    }

    /// Kept beside the installed script, so uninstalling removes it too. Skipped while the plugin isn't on disk yet
    /// (install checks the script loads before writing it); the first load after that saves it.
    static func saveDescriptor(_ descriptor: NovelPluginDescriptor, for pluginID: String) {
        guard NovelPluginRepo.isValidID(pluginID), FileManager.default.fileExists(atPath: codeURL(pluginID).path),
              let data = try? JSONEncoder().encode(descriptor) else { return }
        try? data.write(to: descriptorURL(pluginID), options: .atomic)
    }

    static func package(_ pluginID: String) -> String { packagePrefix + pluginID }

    /// The plugin id in a `SavedSeries.externalPkg`, or nil when the series is not from a novel plugin.
    static func pluginID(fromPackage package: String?) -> String? {
        guard let package, package.hasPrefix(packagePrefix) else { return nil }
        let id = String(package.dropFirst(packagePrefix.count))
        return NovelPluginRepo.isValidID(id) ? id : nil
    }

    /// Fetches and parses a plugin list (20 s, 5 MB).
    static func loadRepo(_ url: URL) async throws -> [NovelPluginItem] {
        try NovelPluginRepo.parse(try await download(url, limit: NovelPluginRepo.maxBytes))
    }

    /// Downloads the script, checks that it loads as a plugin, then writes it and records the install.
    @MainActor
    static func install(_ item: NovelPluginItem, from repo: ExternalRepoRecord, in context: ModelContext) async throws {
        // Read before the download: the repository can be removed while the script downloads.
        let repoURL = repo.url
        guard NovelPluginRepo.isValidID(item.id), let link = item.codeURL else { throw ExternalInstallError.download }
        let data: Data
        do { data = try await download(link, limit: NovelPluginRepo.maxBytes) } catch { throw ExternalInstallError.download }
        guard let code = String(data: data, encoding: .utf8) else { throw NovelPluginError.source("This file isn't a novel source.") }
        let runtime = NovelPluginRuntime.shared
        runtime.forget(item.id)
        try await runtime.load(item.id, code: code)
        var folder = folder(item.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var top = root
        try? top.setResourceValues(values)
        try? folder.setResourceValues(values)
        try data.write(to: codeURL(item.id), options: .atomic)
        InstalledFileCheck.forget()
        let id = item.id
        let existing = try context.fetch(FetchDescriptor<InstalledNovelPluginRecord>(predicate: #Predicate { $0.pluginID == id })).first
        let record = existing ?? InstalledNovelPluginRecord(pluginID: id)
        if existing == nil { context.insert(record) }
        record.apply(item, repoURL: repoURL)
        try context.save()
    }

    /// The Update button on an installed plugin. The list is read again first, so a flag left from an earlier check never
    /// installs a version the repository no longer lists; a plugin that turns out to be current only loses its flag.
    /// Takes the plugin id, not the record: Update all queues several, and one uninstalled while it waits is a deleted
    /// model by its turn. A plugin no longer installed is skipped.
    @MainActor
    static func update(pluginID id: String, in context: ModelContext) async throws {
        let installed = try context.fetch(FetchDescriptor<InstalledNovelPluginRecord>(predicate: #Predicate { $0.pluginID == id }))
        guard let record = installed.first else { return }
        // Read before any wait: the record can be uninstalled while the list loads.
        let repoURL = record.repoURL
        let installedVersion = record.version
        let repos = FetchDescriptor<ExternalRepoRecord>(predicate: #Predicate { $0.url == repoURL })
        guard let listed = try context.fetch(repos).first(where: \.isNovelPlugins), let url = URL(string: listed.url) else {
            throw ExternalInstallError.repositoryRemoved
        }
        let items = try await loadRepo(url)
        // Fetched again: the repository may have been removed while its list loaded.
        guard let repo = try context.fetch(repos).first(where: \.isNovelPlugins) else { throw ExternalInstallError.repositoryRemoved }
        repo.apply(novelPlugins: items)
        guard let item = items.first(where: { $0.id == id }), item.isUpdate(over: installedVersion) else {
            noteUpdates(from: items, repoURL: repo.url, in: context)
            return
        }
        try await install(item, from: repo, in: context)
    }

    /// Removes the script and the plugin's stored values. Library entries from it stay and show as not installed.
    @MainActor
    static func uninstall(_ record: InstalledNovelPluginRecord, in context: ModelContext) {
        if NovelPluginRepo.isValidID(record.pluginID) { try? FileManager.default.removeItem(at: folder(record.pluginID)) }
        InstalledFileCheck.forget()
        NovelPluginRuntime.shared.forget(record.pluginID)
        context.delete(record)
        try? context.save()
    }

    /// Drops records whose script is gone, as after a device restore (scripts are excluded from backups).
    @MainActor
    static func pruneMissing(_ records: [InstalledNovelPluginRecord], in context: ModelContext) {
        let missing = records.filter { !$0.hasFile }
        for record in missing { context.delete(record) }
        if !missing.isEmpty { try? context.save() }
    }

    /// Flags installed plugins this repository lists at a newer version.
    @MainActor
    static func noteUpdates(from items: [NovelPluginItem], repoURL: String, in context: ModelContext) {
        let records = (try? context.fetch(FetchDescriptor<InstalledNovelPluginRecord>())) ?? []
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for record in records where record.repoURL == repoURL {
            guard let item = byID[record.pluginID] else { continue }
            record.updateVersion = item.isUpdate(over: record.version) ? item.version : ""
        }
        try? context.save()
    }

    /// A GET with a 20 second limit that stops reading past `limit` bytes.
    private static func download(_ url: URL, limit: Int) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= Int64(limit) else {
            throw ExternalRepoError.notReachable
        }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > limit { throw ExternalRepoError.notReachable }
        }
        return data
    }
}
