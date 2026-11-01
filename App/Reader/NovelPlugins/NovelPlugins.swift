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
        record.apply(item, repoURL: repo.url)
        try context.save()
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
