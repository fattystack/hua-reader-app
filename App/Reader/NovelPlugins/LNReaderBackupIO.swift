import Foundation
import ReaderCore
import SwiftData

/// Reads an LNReader backup into the Library and writes one LNReader can restore. Reader and LNReader run the same
/// plugins, so a novel is the same one in both when its plugin id and path match. Only novels from plugins move either
/// way: LNReader's local files and Reader's EPUBs stay where they are.
@MainActor
enum LNReaderBackupIO {
    /// The start of an export's file name, before the day: "Reader for LNReader 2026-11-07.zip".
    nonisolated static let exportPrefix = "Reader for LNReader"

    /// Reads and checks the file off the main actor. `url` must already be open for reading (security scope).
    nonisolated static func read(_ url: URL) async throws -> LNReaderBackup {
        try await Task.detached(priority: .userInitiated) { try LNReaderBackup.read(from: url) }.value
    }

    /// Writes the backup's novels into the Library. A novel already here keeps what it has: it joins the Library if the
    /// backup had it there, and takes the backup's place in it only when that was read more recently. A novel whose
    /// plugin isn't installed is counted by plugin name, so it can be installed and the backup imported again.
    static func apply(
        _ backup: LNReaderBackup, context: ModelContext, progress: (Int, Int) -> Void
    ) async throws -> LNReaderImportSummary {
        let items = backup.importItems()
        let installed = Set(try context.fetch(FetchDescriptor<InstalledNovelPluginRecord>()).filter(\.hasFile).map(\.pluginID))
        let stored = try context.fetch(FetchDescriptor<SavedSeries>(predicate: #Predicate { $0.externalPkg != nil }))
        var byKey = Dictionary(
            stored.compactMap { entry in
                NovelPlugins.pluginID(fromPackage: entry.externalPkg).map { (key(pluginID: $0, path: entry.seriesID), entry) }
            },
            uniquingKeysWith: { first, _ in first }
        )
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

        var summary = LNReaderImportSummary()
        summary.local = backup.localNovelCount
        for (index, item) in items.enumerated() {
            if index % 100 == 0 {
                progress(index, items.count)
                await Task.yield() // lets the progress bar draw on a large library
            }
            guard installed.contains(item.pluginID) else {
                if item.inLibrary { summary.missing[backup.pluginName(item.pluginID), default: 0] += 1 }
                continue
            }
            let novelKey = key(pluginID: item.pluginID, path: item.path)
            let entry: SavedSeries
            let isNew: Bool
            if let found = byKey[novelKey] {
                entry = found
                isNew = false
            } else {
                let novel = NovelPluginNovel(name: item.name, path: item.path, cover: item.cover)
                entry = SavedSeries.novelPluginEntry(context, pluginID: item.pluginID, novel: novel)
                entry.chapterCount = item.chapterCount
                byKey[novelKey] = entry
                isNew = true
            }

            let joins = item.inLibrary && !entry.inLibrary
            if joins {
                entry.inLibrary = true
                entry.addedAt = .now
                entry.categoryID = item.categoryName.map { category(named: $0).id.uuidString }
                if item.hasMoreCategories { summary.moreCategories += 1 }
            }
            var changed = false
            if let last = item.lastRead, entry.lastReadAt.map({ $0 < last.at }) ?? true {
                // Reading resumes by the chapter's title first (`novelPluginLocation`), so a list that has grown since
                // still finds it; the position is the fallback.
                entry.lastChapter = last.position
                entry.lastChapterTitle = last.chapterTitle
                entry.lastProgression = last.progression
                entry.lastPage = 0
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
        return summary
    }

    private static func key(pluginID: String, path: String) -> String { pluginID + "\n" + path }

    // MARK: Export

    /// The novels from plugins that are in the Library or have reading history, or nil when there are none.
    static func export(context: ModelContext, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> LNReaderExported? {
        let categories = try context.fetch(FetchDescriptor<CategoryRecord>())
        let names = Dictionary(categories.map { ($0.id.uuidString, $0.name) }, uniquingKeysWith: { first, _ in first })
        let entries = try context.fetch(FetchDescriptor<SavedSeries>(predicate: #Predicate { $0.externalPkg != nil }))
        var seen = Set<String>()
        let snapshots = entries.compactMap { entry -> LNReaderSnapshot? in
            guard let pluginID = NovelPlugins.pluginID(fromPackage: entry.externalPkg), entry.inLibrary || entry.lastReadAt != nil,
                  seen.insert(key(pluginID: pluginID, path: entry.seriesID)).inserted else { return nil }
            return LNReaderSnapshot(
                pluginID: pluginID, path: entry.seriesID, title: entry.title, cover: entry.thumbnailURL, inLibrary: entry.inLibrary,
                categoryName: entry.categoryID.flatMap { names[$0] }, lastChapter: entry.lastChapter,
                lastChapterTitle: entry.lastChapterTitle, lastProgression: entry.lastProgression, lastReadAt: entry.lastReadAt
            )
        }
        .sorted { ($0.inLibrary ? 0 : 1, $0.title.localizedLowercase) < ($1.inLibrary ? 0 : 1, $1.title.localizedLowercase) }
        guard !snapshots.isEmpty else { return nil }
        let categoryNames = categories.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }

        return try await Task.detached(priority: .userInitiated) {
            var novels: [LNReaderExport.Novel] = []
            var withoutChapters = 0
            for (index, snapshot) in snapshots.enumerated() {
                progress(index, snapshots.count)
                let storeKey = NovelChapterStore.novelKey(pluginID: snapshot.pluginID, novelPath: snapshot.path)
                let detail = NovelChapterStore.readCachedDetail(novelKey: storeKey)
                let chapters = detail?.chapters ?? []
                if chapters.isEmpty { withoutChapters += 1 }
                novels.append(LNReaderExport.Novel(
                    pluginID: snapshot.pluginID, path: snapshot.path, name: snapshot.title.isEmpty ? (detail?.name ?? snapshot.path) : snapshot.title,
                    cover: snapshot.cover ?? detail?.cover, summary: detail?.summary, author: detail?.author, artist: detail?.artist,
                    genres: detail?.genres, status: detail?.status, inLibrary: snapshot.inLibrary, categoryName: snapshot.categoryName,
                    chapters: chapters, currentChapter: Self.current(snapshot, in: chapters), progression: snapshot.lastProgression,
                    lastReadAt: snapshot.lastReadAt
                ))
            }
            progress(snapshots.count, snapshots.count)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).zip")
            // Gone already once it is saved; this cleans up after a failure.
            defer { try? FileManager.default.removeItem(at: file) }
            try LNReaderExport.write(novels, categories: categoryNames, to: file)
            let saved = try BackupFolder.save(file, date: .now, prefix: Self.exportPrefix, fileExtension: "zip")
            return LNReaderExported(saved: saved, novels: novels.count, withoutChapters: withoutChapters)
        }.value
    }

    /// The chapter reading got to, found as `SavedSeries.novelPluginLocation` finds it: by title, then by position.
    private nonisolated static func current(_ snapshot: LNReaderSnapshot, in chapters: [NovelPluginChapter]) -> Int? {
        guard snapshot.lastReadAt != nil, !chapters.isEmpty else { return nil }
        let index = snapshot.lastChapterTitle.flatMap { title in chapters.firstIndex { $0.name == title } } ?? (snapshot.lastChapter - 1)
        return chapters.indices.contains(index) ? index : nil
    }
}

/// What an LNReader export saved.
struct LNReaderExported: Sendable {
    let saved: BackupFolder.Saved
    let novels: Int
    /// Novels with no chapter list saved on this device; LNReader fetches theirs when it refreshes them.
    let withoutChapters: Int
}

/// A novel as the export needs it, copied off its model so its files can be read away from the main actor.
private struct LNReaderSnapshot: Sendable {
    let pluginID: String
    let path: String
    let title: String
    let cover: String?
    let inLibrary: Bool
    let categoryName: String?
    let lastChapter: Int
    let lastChapterTitle: String?
    let lastProgression: Double
    let lastReadAt: Date?
}
