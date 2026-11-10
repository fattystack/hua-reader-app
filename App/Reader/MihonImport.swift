import ReaderCore
import SwiftData
import UniformTypeIdentifiers

extension UTType {
    /// Mihon's backup file (.tachibk). Older Tachiyomi backups end in .proto.gz and are picked as gzip.
    static let mihonBackup = UTType(importedAs: "com.fattystack.huareader.tachibk")
    /// The same file under the identifier Mango Reader builds declared. A build still on the device can win .tachibk for
    /// it, and the picker would then grey the file out. Nil when no installed app declares it.
    static let legacyMihonBackup = UTType("com.fattystack.mangoreader.tachibk")
}

/// Imports a Mihon or Tachiyomi backup. Each series is matched to an installed extension by its source id, and goes
/// into the Library as a series from that extension, with the chapters marked read, the chapter read last and its
/// category, and its MyAnimeList and AniList links. Extensions the series need are installed first from the repositories
/// added here; no chapters or pages are downloaded, and nothing already here is overwritten: reading progress only moves
/// forward, and a series linked here keeps its link.
@MainActor
enum MihonImport {
    /// Reads and decodes the file, and works out what it adds, off the main actor. `url` must already be open for
    /// reading (security scope).
    nonisolated static func read(_ url: URL) async throws -> (backup: MihonBackup, items: [MihonImportItem]) {
        try await Task.detached(priority: .userInitiated) {
            // Coordinated, so a backup in iCloud Drive that isn't downloaded yet is downloaded first.
            let data = try BackupFolder.read(url) { url in
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard size <= MihonBackup.maxFileBytes else { throw MihonBackupError.tooLarge }
                // The size above can be missing; the bytes read are the last word. Not mapped: the coordinated read
                // ends when this closure returns.
                return try Data(contentsOf: url)
            }
            guard data.count <= MihonBackup.maxFileBytes else { throw MihonBackupError.tooLarge }
            let backup = try MihonBackup.decode(data)
            return (backup, backup.importItems())
        }.value
    }

    /// The installed source for each of `ids`. Every installed package's engine is asked which sources it has, one
    /// package at a time; packages named like a source in the backup go first, and the asking stops once every id is
    /// matched. A package whose engine fails is passed over.
    static func match(
        _ ids: Set<Int64>, names: [Int64: String], context: ModelContext, progress: (Int, Int) -> Void
    ) async -> [Int64: MihonInstalledSource] {
        guard !ids.isEmpty else { return [:] }
        let records = ((try? context.fetch(FetchDescriptor<InstalledExtensionRecord>())) ?? []).filter(\.hasFile)
        let wanted = Set(names.values.map(Self.squashed))
        let packages = records.map(\.pkg).sorted { lhs, rhs in
            let left = wanted.contains(Self.squashed(lastComponent(lhs))), right = wanted.contains(Self.squashed(lastComponent(rhs)))
            return left != right ? left : lhs < rhs
        }
        var installed: [MihonInstalledSource] = []
        var foundByID = Set<Int64>()
        for (done, pkg) in packages.enumerated() {
            progress(done, packages.count)
            guard let infos = try? await ExternalSources.adapter(pkg).sources() else { continue }
            let sources = infos.map { MihonInstalledSource(pkg: pkg, index: $0.index, name: $0.name, lang: $0.lang) }
            installed += sources
            for source in sources {
                foundByID.formUnion(MihonSourceID.versionIDs.map { MihonSourceID.make(name: source.name, lang: source.lang, versionID: $0) })
            }
            // Matching by name alone needs every package asked, to be sure the name is unique; by id it doesn't.
            if ids.isSubset(of: foundByID) { break }
        }
        progress(packages.count, packages.count)
        return MihonSourceMatch.match(ids, names: names, installed: installed)
    }

    /// An extension to install for the backup's series, and the link of the repository that lists it. The link, not
    /// the record: the repository can be removed while earlier installs download.
    struct PlannedInstall {
        let source: ExternalSource
        let repoURL: String
    }

    /// The extensions that provide `ids`, from the extension repositories added here, and how many repositories
    /// couldn't be read. Each repository is read again (as an update does), and one whose signing key changed is
    /// passed over. A package that is installed already is left out: its sources were asked for and none was the one
    /// wanted.
    static func plan(
        _ ids: Set<Int64>, names: [Int64: String], context: ModelContext, progress: (Int, Int) -> Void
    ) async -> (plans: [PlannedInstall], unreachable: Int) {
        guard !ids.isEmpty else { return ([], 0) }
        let links = ((try? context.fetch(FetchDescriptor<ExternalRepoRecord>())) ?? [])
            .filter { !$0.isNovelPlugins && !$0.signingKeyChanged }
            .sorted { $0.addedAt < $1.addedAt }
            .map(\.url)
        var loaded: [(url: String, repo: ExternalRepo)] = []
        var unreachable = 0
        for (done, link) in links.enumerated() {
            progress(done, links.count)
            guard let url = URL(string: link), let repo = try? await ExternalSources.load(url) else {
                unreachable += 1
                continue
            }
            // Fetched again: the repository can be removed while its listing loads.
            guard let record = repoRecord(link, context: context) else { continue }
            record.apply(repo)
            if !record.signingKeyChanged { loaded.append((link, repo)) }
        }
        progress(links.count, links.count)
        try? context.save()

        let installed = Set(((try? context.fetch(FetchDescriptor<InstalledExtensionRecord>())) ?? []).filter(\.hasFile).map(\.pkg))
        let found = MihonRepoMatch.packages(for: ids, names: names, repos: loaded.map { $0.repo.sources })
        var seen = Set<String>()
        let plans = found.values
            .sorted { $0.source.name.localizedStandardCompare($1.source.name) == .orderedAscending }
            .compactMap { package -> PlannedInstall? in
                let pkg = package.source.packageName
                guard !installed.contains(pkg), seen.insert(pkg).inserted else { return nil }
                return PlannedInstall(source: package.source, repoURL: loaded[package.repo].url)
            }
        return (plans, unreachable)
    }

    /// The extension repository added under `url`, if it is still there.
    private static func repoRecord(_ url: String, context: ModelContext) -> ExternalRepoRecord? {
        let descriptor = FetchDescriptor<ExternalRepoRecord>(predicate: #Predicate { $0.url == url })
        return ((try? context.fetch(descriptor)) ?? []).first { !$0.isNovelPlugins }
    }

    /// Installs each planned extension in turn, as its Install button would. Returns the names installed and the
    /// names that failed (a download that didn't finish, a package installed from another repository, or a repository
    /// removed meanwhile).
    static func install(
        _ plans: [PlannedInstall], context: ModelContext, progress: (Int, Int) -> Void
    ) async -> (installed: [String], failed: [String]) {
        var installed: [String] = [], failed: [String] = []
        for (done, plan) in plans.enumerated() {
            progress(done, plans.count)
            let name = displayName(plan.source.name)
            do {
                // Fetched now: an earlier install's download leaves time for the repository to be removed.
                guard let repo = repoRecord(plan.repoURL, context: context) else { throw ExternalInstallError.repositoryRemoved }
                try await ExternalSources.install(plan.source, from: repo, in: context)
                installed.append(name)
            } catch {
                failed.append(name)
            }
        }
        progress(plans.count, plans.count)
        return (installed, failed)
    }

    /// "Tachiyomi: Asura Scans" as "Asura Scans".
    private static func displayName(_ name: String) -> String {
        name.hasPrefix("Tachiyomi: ") ? String(name.dropFirst("Tachiyomi: ".count)) : name
    }

    /// Writes the series into the Library. A series already here keeps what it has: it joins the Library if the
    /// backup had it there, gains the chapters the backup marks read, and takes the backup's last read chapter only
    /// when that is newer than its own. Its tracking links go to `trackers` under the title its series page links by.
    static func apply(
        _ items: [MihonImportItem], matches: [Int64: MihonInstalledSource], names: [Int64: String],
        context: ModelContext, trackers: Trackers?, progress: (Int, Int) -> Void
    ) async throws -> MihonImportSummary {
        let stored = try context.fetch(FetchDescriptor<SavedSeries>(predicate: #Predicate { $0.externalPkg != nil }))
        var byKey = Dictionary(stored.compactMap { entry in entry.externalKey.map { ($0, entry) } }, uniquingKeysWith: { first, _ in first })
        var categories = Dictionary(
            try context.fetch(FetchDescriptor<CategoryRecord>()).map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { first, _ in first }
        )
        func category(named name: String) -> CategoryRecord {
            if let found = categories[name.lowercased()] { return found }
            let made = CategoryRecord(name: name)
            context.insert(made)
            categories[name.lowercased()] = made
            return made
        }

        var summary = MihonImportSummary()
        var tracked: [String: [MihonTrackerLink]] = [:]
        for (index, item) in items.enumerated() {
            if index % 100 == 0 {
                progress(index, items.count)
                await Task.yield() // lets the progress bar draw on a large library
            }
            guard let source = matches[item.sourceID] else {
                if item.inLibrary { summary.missing[names[item.sourceID] ?? MihonImportSummary.unknownSource, default: 0] += 1 }
                continue
            }
            let key = SavedSeries.externalKey(pkg: source.pkg, source: source.index, url: item.url)
            let entry: SavedSeries
            let isNew: Bool
            if let found = byKey[key] {
                entry = found
                isNew = false
            } else if !item.inLibrary && item.lastRead == nil {
                // Read marks with no history: they only matter to a series already here, and a new entry for them
                // would be kept where nothing shows it.
                continue
            } else {
                entry = SavedSeries.newExternal(
                    pkg: source.pkg, source: source.index, url: item.url, title: item.title, thumbnailURL: item.thumbnailURL
                )
                context.insert(entry)
                byKey[key] = entry
                isNew = true
            }
            if entry.externalSeries == nil {
                // No memo: the source hands one back the first time the series page or the Updates check asks it.
                let series = ExternalSeries(
                    title: item.title, author: item.author, artist: item.artist, description: item.description,
                    genre: item.genre, status: item.status, thumbnail_url: item.thumbnailURL, url: item.url
                )
                entry.refreshExternal(series, chapterCount: item.chapterCount)
            }
            if !item.tracking.isEmpty {
                // The series page links by the title of the series it opens, which is the stored copy's.
                tracked[entry.externalRoute?.series.title ?? item.title, default: []] += item.tracking
            }

            let joins = item.inLibrary && !entry.inLibrary
            if joins {
                entry.inLibrary = true
                entry.addedAt = item.addedAt ?? .now
                entry.categoryID = item.categoryName.map { category(named: $0).id.uuidString }
                if item.hasMoreCategories { summary.moreCategories += 1 }
            }
            var changed = false
            var log = entry.externalChapterLog
            if log.markRead(item.readChapterURLs) {
                entry.externalChapterLog = log
                changed = true
            }
            if let last = item.lastRead, entry.lastReadAt.map({ $0 < last.at }) ?? true {
                entry.lastChapterTitle = last.chapterTitle
                if last.position > 0 { entry.lastChapter = last.position }
                entry.lastPage = last.page
                entry.lastProgression = last.finished ? 1 : 0
                entry.lastReadAt = last.at
                changed = true
            }

            if joins {
                summary.added += 1
            } else if isNew {
                summary.history += 1
            } else if changed {
                summary.updated += 1
            } else {
                summary.unchanged += 1
            }
        }
        progress(items.count, items.count)
        try context.save()
        if let trackers { summary.tracked = trackers.adopt(tracked) }
        return summary
    }

    private static func lastComponent(_ pkg: String) -> String { pkg.split(separator: ".").last.map(String.init) ?? pkg }

    /// Letters and digits only, lower case: "Asura Scans" and the package "asurascans" meet as "asurascans".
    private static func squashed(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }
}
