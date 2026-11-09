import ReaderCore
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let readerBackup = UTType(exportedAs: "com.fattystack.huareader.backup")
    /// Backups from before the rename to Hua Reader (.mangobk, .mrbackup). Imported, not exported, so a Mango Reader
    /// build still on the device can own the type: whichever declaration iOS picks, the file has this identifier.
    static let legacyReaderBackup = UTType(importedAs: "com.fattystack.mangoreader.backup")
}

struct BackupSection: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @State private var working: String?
    @State private var progress: (done: Int, total: Int)?
    /// The folder the last backup was saved to, for Show in Files on the alert that says so.
    @State private var savedFolder: URL?
    @State private var importing = false
    /// Which kind of backup the file picker is open for. One picker serves them all: two `fileImporter`s on one view
    /// don't both work.
    @State private var importKind = ImportKind.reader
    @State private var message: String?
    /// Repositories the restored backup lists, waiting for the user to add them or not.
    @State private var offeredRepos: [BackupExternalRepo] = []
    @State private var askRepos = false
    /// What the restore did, shown with the repository question.
    @State private var restoreSummary = ""
    /// A Mihon backup read and waiting on the repository question: it goes on once the user answers, so extensions
    /// from repositories they add can be installed for it.
    @State private var pendingMihon: (backup: MihonBackup, items: [MihonImportItem])?

    var body: some View {
        Section {
            Button("Create backup") { Task { await create() } }
                .disabled(working != nil)
            Button("Restore backup") {
                importKind = .reader
                importing = true
            }
            .disabled(working != nil)
            Button("Import from Mihon or Tachiyomi") {
                importKind = .mihon
                importing = true
            }
            .disabled(working != nil)
            Button("Import from LNReader") {
                importKind = .lnreader
                importing = true
            }
            .disabled(working != nil)
            Button("Export for LNReader") { Task { await exportLNReader() } }
                .disabled(working != nil)
            if let working {
                VStack(alignment: .leading, spacing: 6) {
                    if let progress, progress.total > 0 {
                        ProgressView(value: Double(progress.done), total: Double(progress.total))
                        Text("\(working) \(progress.done) of \(progress.total)")
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    } else {
                        ProgressView(working)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("Backups")
        } footer: {
            Text(footer)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: importKind.contentTypes) { result in
            switch result {
            case .success(let url):
                let kind = importKind
                Task {
                    switch kind {
                    case .reader: await restore(from: url)
                    case .mihon: await importMihon(from: url)
                    case .lnreader: await importLNReader(from: url)
                    }
                }
            case .failure(let error): message = error.localizedDescription
            }
        }
        .alert("Backups", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil; savedFolder = nil } })) {
            if let folder = savedFolder, let url = BackupFolder.filesAppURL(folder) {
                Button("Show in Files") { openURL(url) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        // A plain flag, not one derived from offeredRepos: the Add button still reads the list after the alert closes.
        .alert("Add repositories from this backup?", isPresented: $askRepos) {
            Button(offeredRepos.count == 1 ? "Add Repository" : "Add Repositories") {
                addOfferedRepos()
                continueMihon()
            }
            Button("Don’t Add", role: .cancel) {
                offeredRepos = []
                continueMihon()
            }
        } message: {
            Text(repoQuestion)
        }
    }

    private enum ImportKind {
        /// Reader's own backup (.huabk, or .mangobk and .mrbackup from before the renames).
        case reader
        case mihon
        case lnreader

        var contentTypes: [UTType] {
            switch self {
            case .reader: [.readerBackup, .legacyReaderBackup]
            // Older Tachiyomi backups end in .proto.gz.
            case .mihon: [.mihonBackup, .gzip] + [UTType.legacyMihonBackup].compactMap { $0 }
            case .lnreader: [.zip]
            }
        }
    }

    private var footer: String {
        "\(Self.whereBackupsGo) A backup (.huabk) saves your library list, saved series, repositories, reading progress, categories and covers. It does not include the pages themselves. Restoring adds comics whose pages are still on this device and moves reading progress forward, and asks before adding any repositories. Nothing is overwritten.\n\nA Mihon or Tachiyomi backup (.tachibk or .proto.gz) adds its library series, with the chapters you read, the chapter you read last and their categories. Extensions its series need that aren’t installed are installed first from the repositories added here, and the backup offers its own repositories before that. Series whose extension no repository lists are named so you can add one and import again.\n\nAn LNReader backup (.zip) adds its library novels, with the chapter you read last and their categories. Novel sources they need that aren’t installed are installed first from the novel repositories added here. Export for LNReader saves your novels from novel sources as a .zip beside your backups, for LNReader 2.1 or later to restore (More › Backup › Restore backup there). LNReader adds them to the library it has, and novels it already has stay as they are. Each export also puts its novels in a category named for it, such as From Reader 2026-11-07 14:05:09, so they show even when a category of the same name is already there. EPUBs and files imported into LNReader stay where they are."
    }

    /// The restore summary, then each repository the backup lists with its address and signing key, so the user sees
    /// exactly what they would be trusting.
    private var repoQuestion: String {
        let count = offeredRepos.count == 1 ? "a repository" : "\(offeredRepos.count) repositories"
        var lines: [String] = [restoreSummary, "", "This backup also lists \(count):"]
        for repo in offeredRepos.prefix(8) {
            let host = URL(string: repo.url)?.host ?? repo.url
            let name = repo.name.isEmpty || repo.name == host ? host : "\(repo.name) (\(host))"
            let key = repo.fingerprint.filter(\.isHexDigit)
            lines.append(key.isEmpty ? "• \(name)" : "• \(name), key \(ExternalRepo.shortFingerprint(key))")
        }
        if offeredRepos.count > 8 { lines.append("and \(offeredRepos.count - 8) more") }
        lines += ["", "Sources you install from a repository run on this device. Add only repositories you trust."]
        return lines.joined(separator: "\n")
    }

    private func addOfferedRepos() {
        let repos = offeredRepos
        offeredRepos = []
        do {
            // Read again: one may have been added by hand while the question was up.
            let known = Set(try context.fetch(FetchDescriptor<ExternalRepoRecord>()).map(\.url))
            for item in repos where !known.contains(item.url) { context.insert(ExternalRepoRecord(backup: item)) }
            try context.save()
        } catch {
            message = error.localizedDescription
        }
    }

    private func create() async {
        working = "Adding cover"
        progress = nil
        defer { working = nil }
        do {
            let comics = try context.fetch(FetchDescriptor<ComicRecord>())
            let categories = try context.fetch(FetchDescriptor<CategoryRecord>())
            let defaults = UserDefaults.standard
            let backup = Backup(
                categories: categories.map { BackupCategory(id: $0.id.uuidString, name: $0.name, createdAt: $0.createdAt) },
                comics: comics.map {
                    BackupComic(
                        id: $0.id.uuidString, title: $0.title, pageCount: $0.pageCount, coverFileName: $0.coverFileName,
                        sourceRaw: $0.sourceRaw, addedAt: $0.addedAt, lastReadAt: $0.lastReadAt, lastPage: $0.lastPage,
                        modeRaw: $0.modeRaw, categoryID: $0.category?.id.uuidString,
                        bookmarks: $0.bookmarks, seriesStatusRaw: $0.seriesStatusRaw,
                        contentTypeRaw: $0.contentTypeRaw.isEmpty ? nil : $0.contentTypeRaw,
                        lastProgression: $0.isNovel ? $0.lastProgression : nil
                    )
                },
                settings: BackupSettings(
                    appearance: defaults.string(forKey: "appearance"),
                    hapticsEnabled: defaults.object(forKey: "hapticsEnabled") as? Bool,
                    defaultReadingMode: defaults.string(forKey: ReadingMode.defaultPreferenceKey)
                ),
                savedSeries: try context.fetch(FetchDescriptor<SavedSeries>()).filter(\.inLibrary).compactMap { series in
                    series.serverID.map {
                        BackupSavedSeries(
                            serverID: $0.uuidString, seriesID: series.seriesID, title: series.title, thumbnailURL: series.thumbnailURL,
                            addedAt: series.addedAt, inLibrary: true, lastChapter: series.lastChapter, chapterCount: series.chapterCount,
                            statusRaw: series.statusRaw
                        )
                    }
                },
                externalRepos: try context.fetch(FetchDescriptor<ExternalRepoRecord>()).map {
                    BackupExternalRepo(url: $0.url, name: $0.name, website: $0.website, fingerprint: $0.fingerprint, addedAt: $0.addedAt, kind: $0.kindRaw.isEmpty ? nil : $0.kindRaw)
                }
            )
            let covers = Dictionary(uniqueKeysWithValues: comics.compactMap { comic in
                LibraryFiles.pageURL(id: comic.id, file: comic.coverFileName)
                    .flatMap { FileManager.default.fileExists(atPath: $0.path) ? (comic.id.uuidString, $0) : nil }
            })
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(BackupArchive.fileExtension)")
            // Gone already once it is saved; this cleans up after a failure.
            defer { try? FileManager.default.removeItem(at: file) }
            let saved = try await Task.detached {
                try BackupArchive.write(backup, covers: covers, to: file) { done, total in
                    Task { @MainActor in progress = (done, total) }
                }
                return try BackupFolder.save(file, date: .now)
            }.value
            var text = "Saved “\(saved.file.lastPathComponent)” to \(Self.place(inICloud: saved.inICloud))."
            if let error = saved.iCloudError { text += " iCloud Drive couldn’t take it, so it is on this device. \(error)" }
            savedFolder = saved.folder
            message = text
        } catch {
            message = "Couldn’t create the backup. \(error.localizedDescription)"
        }
    }

    /// The folder as the Files app names it.
    private static func place(inICloud: Bool) -> String {
        inICloud ? "iCloud Drive › Reader › Backups" : "\(onMyDevice) › Reader › Backups"
    }

    private static var onMyDevice: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "On My iPad" : "On My iPhone"
    }

    private static var whereBackupsGo: String {
        CloudSync.isAvailable
            ? "Create backup saves to iCloud Drive › Reader › Backups, or to \(onMyDevice) › Reader › Backups when iCloud Drive is off."
            : "Create backup saves to \(onMyDevice) › Reader › Backups in the Files app."
    }

    private func restore(from source: URL) async {
        working = "Restoring comic"
        progress = nil
        let scoped = source.startAccessingSecurityScopedResource()
        let covers = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            if scoped { source.stopAccessingSecurityScopedResource() }
            try? FileManager.default.removeItem(at: covers)
            working = nil
        }
        do {
            let backup = try await Task.detached {
                try BackupArchive.read(from: source, coversInto: covers) { done, total in
                    Task { @MainActor in progress = (done, total) }
                }
            }.value
            let summary = try apply(backup, covers: covers)
            let known = Set(try context.fetch(FetchDescriptor<ExternalRepoRecord>()).map(\.url))
            let offered = BackupExternalRepo.offered(backup.externalRepos ?? [], known: known)
            if offered.isEmpty {
                message = summary
            } else {
                restoreSummary = summary
                offeredRepos = offered
                askRepos = true
            }
        } catch {
            message = error.localizedDescription
        }
    }

    /// Imports a Mihon or Tachiyomi backup. The repositories it lists are offered first, as a restore offers them, so
    /// the extensions its series need can come from them too; the import goes on whatever the answer.
    private func importMihon(from source: URL) async {
        working = "Reading backup"
        progress = nil
        let scoped = source.startAccessingSecurityScopedResource()
        let read: (backup: MihonBackup, items: [MihonImportItem])
        do {
            read = try await MihonImport.read(source)
            if scoped { source.stopAccessingSecurityScopedResource() }
        } catch {
            if scoped { source.stopAccessingSecurityScopedResource() }
            working = nil
            message = error.localizedDescription
            return
        }
        let known = Set(((try? context.fetch(FetchDescriptor<ExternalRepoRecord>())) ?? []).map(\.url))
        let offered = read.backup.offeredRepos(known: known)
        guard !offered.isEmpty else {
            await finishMihon(read.backup, items: read.items)
            return
        }
        // Held at "Reading backup" while the question is up, so nothing else starts.
        let library = read.items.filter(\.inLibrary).count
        restoreSummary = "This backup has \(library) series in its library. Extensions they need that aren’t installed are "
            + "installed from your repositories, and from these if you add them, before the series are added."
        pendingMihon = read
        offeredRepos = offered
        askRepos = true
    }

    /// Goes on with the Mihon import that waited on the repository question.
    private func continueMihon() {
        guard let pending = pendingMihon else { return }
        pendingMihon = nil
        Task { await finishMihon(pending.backup, items: pending.items) }
    }

    /// Installs the extensions the backup's library series need, then adds the series with their categories.
    private func finishMihon(_ backup: MihonBackup, items: [MihonImportItem]) async {
        defer {
            working = nil
            progress = nil
        }
        do {
            let names = backup.sourceNames
            let ids = Set(items.map(\.sourceID))
            let report: (Int, Int) -> Void = { done, total in progress = (done, total) }
            working = "Checking extension"
            progress = nil
            var matches = await MihonImport.match(ids, names: names, context: context, progress: report)
            // Only library series bring an extension in; history alone doesn't.
            let wanted = Set(items.filter(\.inLibrary).map(\.sourceID)).subtracting(matches.keys)
            var installed: [String] = [], failed: [String] = [], unlisted: [String] = []
            var unreachable = 0
            if !wanted.isEmpty {
                working = "Checking repository"
                progress = nil
                let planned = await MihonImport.plan(wanted, names: names, context: context, progress: report)
                let plans = planned.plans
                unreachable = planned.unreachable
                unlisted = Set(planned.unlisted.map { names[$0] ?? MihonImportSummary.unknownSource }).sorted()
                if !plans.isEmpty {
                    working = "Installing extension"
                    progress = nil
                    (installed, failed) = await MihonImport.install(plans, context: context, progress: report)
                }
                if !installed.isEmpty {
                    working = "Checking extension"
                    progress = nil
                    matches = await MihonImport.match(ids, names: names, context: context, progress: report)
                }
            }
            working = "Adding series"
            progress = nil
            var summary = try await MihonImport.apply(items, matches: matches, names: names, context: context, progress: report)
            summary.installed = installed
            summary.notInstalled = failed
            summary.unreachableRepos = unreachable
            summary.notListed = unlisted
            message = summary.text
        } catch {
            message = error.localizedDescription
        }
    }

    /// Imports an LNReader backup's novels, installing the novel sources they need from the repositories added here.
    private func importLNReader(from source: URL) async {
        working = "Reading backup"
        progress = nil
        var scoped = source.startAccessingSecurityScopedResource()
        defer {
            if scoped { source.stopAccessingSecurityScopedResource() }
            working = nil
            progress = nil
        }
        do {
            let backup = try await LNReaderBackupIO.read(source)
            if scoped { source.stopAccessingSecurityScopedResource() }
            scoped = false
            let report: (Int, Int) -> Void = { done, total in progress = (done, total) }
            // Plugins the library novels need are installed first, from the novel plugin repositories added here.
            var installed: [String] = [], failed: [String] = [], unlisted: [String] = []
            var unreachable = 0
            let wanted = LNReaderBackupIO.wantedPlugins(backup, context: context)
            if !wanted.isEmpty {
                working = "Checking repository"
                progress = nil
                let planned = await LNReaderBackupIO.plan(wanted, context: context, progress: report)
                unreachable = planned.unreachable
                unlisted = Set(planned.unlisted.map(backup.pluginName)).sorted()
                if !planned.plans.isEmpty {
                    working = "Installing novel source"
                    progress = nil
                    (installed, failed) = await LNReaderBackupIO.install(planned.plans, context: context, progress: report)
                }
            }
            working = "Adding novel"
            progress = nil
            var summary = try await LNReaderBackupIO.apply(backup, context: context, progress: report)
            summary.installed = installed
            summary.notInstalled = failed
            summary.unreachableRepos = unreachable
            summary.notListed = unlisted
            message = summary.text
        } catch {
            message = error.localizedDescription
        }
    }

    /// Saves Reader's novels from plugins as a backup LNReader restores, beside Reader's own backups.
    private func exportLNReader() async {
        working = "Exporting novel"
        progress = nil
        defer {
            working = nil
            progress = nil
        }
        do {
            let exported = try await LNReaderBackupIO.export(context: context) { done, total in
                Task { @MainActor in progress = (done, total) }
            }
            guard let exported else {
                message = "There are no novels from novel sources in the Library or History to export."
                return
            }
            let count = exported.novels == 1 ? "1 novel" : "\(exported.novels) novels"
            var text = "Saved \(count) to “\(exported.saved.file.lastPathComponent)” in \(Self.place(inICloud: exported.saved.inICloud))."
            if let error = exported.saved.iCloudError { text += " iCloud Drive couldn’t take it, so it is on this device. \(error)" }
            text += " Copy it to the device with LNReader and open More › Backup › Restore backup there. LNReader names any novel sources it needs installed."
            if exported.withoutChapters > 0 {
                let them = exported.withoutChapters == 1 ? "1 novel has" : "\(exported.withoutChapters) novels have"
                text += " \(them) no chapter list saved here, so LNReader fetches it when it updates the library."
            }
            savedFolder = exported.saved.folder
            message = text
        } catch {
            message = "Couldn’t export for LNReader. \(error.localizedDescription)"
        }
    }

    private func apply(_ backup: Backup, covers: URL) throws -> String {
        var categories = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<CategoryRecord>()).map { ($0.id.uuidString, $0) })
        let existing = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<ComicRecord>()).map { ($0.id.uuidString, $0) })
        let incomingCategories = Dictionary(uniqueKeysWithValues: backup.categories.map { ($0.id, $0) })
        var created = 0, updated = 0, skipped = 0
        for (index, comic) in backup.comics.enumerated() {
            progress = (index + 1, backup.comics.count)
            let id = UUID(uuidString: comic.id)!
            let found = existing[comic.id]
            let hasFiles = LibraryFiles.hasFiles(id: id)
            switch Backup.action(for: comic, existingLastReadAt: found.map(\.lastReadAt), hasPageFiles: hasFiles) {
            case .skip:
                skipped += 1
            case .keep:
                // Progress stays, but On Hold is not progress and should still come back from the backup.
                if let raw = comic.seriesStatusRaw { found?.seriesStatusRaw = raw }
            case .updateProgress:
                found?.lastPage = comic.lastPage
                found?.lastProgression = comic.lastProgression ?? 0
                found?.lastReadAt = comic.lastReadAt
                found?.bookmarks = comic.bookmarks ?? found?.bookmarks ?? []
                if let raw = comic.seriesStatusRaw { found?.seriesStatusRaw = raw }
                updated += 1
            case .create:
                let record = ComicRecord(
                    id: id, title: comic.title, pageCount: comic.pageCount, coverFileName: comic.coverFileName,
                    sourceRaw: comic.sourceRaw, addedAt: comic.addedAt, modeRaw: comic.modeRaw
                )
                record.lastReadAt = comic.lastReadAt
                record.lastPage = comic.lastPage
                record.lastProgression = comic.lastProgression ?? 0
                record.bookmarks = comic.bookmarks ?? []
                record.seriesStatusRaw = comic.seriesStatusRaw ?? ""
                record.contentTypeRaw = comic.contentTypeRaw ?? ""
                if let categoryID = comic.categoryID {
                    if categories[categoryID] == nil, let source = incomingCategories[categoryID], let uuid = UUID(uuidString: source.id) {
                        let category = CategoryRecord(name: source.name)
                        category.id = uuid
                        category.createdAt = source.createdAt
                        context.insert(category)
                        categories[categoryID] = category
                    }
                    record.category = categories[categoryID]
                }
                context.insert(record)
                created += 1
            }
            // Put back a cover that went missing; never replace one that is there.
            if hasFiles, let url = LibraryFiles.pageURL(id: id, file: comic.coverFileName),
               !FileManager.default.fileExists(atPath: url.path),
               FileManager.default.fileExists(atPath: covers.appendingPathComponent(comic.id).path) {
                try FileManager.default.copyItem(at: covers.appendingPathComponent(comic.id), to: url)
            }
        }
        // Saved series are metadata only. A missing one is added. An existing one's reading progress stays;
        // On Hold is applied when this backup recorded it (older backups omit the field and leave it alone).
        for item in backup.savedSeries ?? [] {
            guard let server = UUID(uuidString: item.serverID) else { continue }
            if let existing = SavedSeries.find(context, server: server, series: item.seriesID) {
                if let raw = item.statusRaw { existing.statusRaw = raw }
                continue
            }
            let record = SavedSeries(serverID: server, seriesID: item.seriesID, title: item.title, thumbnailURL: item.thumbnailURL)
            record.addedAt = item.addedAt
            record.inLibrary = true
            record.lastChapter = item.lastChapter
            record.chapterCount = item.chapterCount
            record.statusRaw = item.statusRaw ?? ""
            context.insert(record)
        }
        // Repositories are not added here: restore asks first (offeredRepos).
        try context.save()
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "appearance") == nil, let value = backup.settings.appearance { defaults.set(value, forKey: "appearance") }
        if defaults.object(forKey: "hapticsEnabled") == nil, let value = backup.settings.hapticsEnabled { defaults.set(value, forKey: "hapticsEnabled") }
        if defaults.object(forKey: ReadingMode.defaultPreferenceKey) == nil, let value = backup.settings.defaultReadingMode {
            defaults.set(value, forKey: ReadingMode.defaultPreferenceKey)
        }
        return "Added \(created), updated progress on \(updated), skipped \(skipped) whose pages aren’t on this device."
    }
}
