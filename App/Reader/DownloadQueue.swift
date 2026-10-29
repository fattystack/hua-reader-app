import ReaderCore
import SwiftData
import SwiftUI

extension OPDSEntry {
    /// What a download of this entry fetches: the archive if there is one, then a PDF, else a single image.
    var downloadAcquisition: OPDSAcquisition? {
        acquisitions.first { $0.kind == .archive } ?? acquisitions.first { $0.kind == .pdf }
            ?? acquisitions.first { $0.kind == .image }
    }
}

/// Runs every queued download side by side and hands each file to the importer. The transfers go through
/// `BackgroundDownloads`, so they keep going after the app is left or the phone is locked.
// shortcut: the queue lives in memory. If iOS ends the suspended app, unfinished items are dropped and need queueing again.
@MainActor
@Observable
final class DownloadQueue {
    /// Produces the file or folder the importer gets for one item, inside that item's empty staging folder.
    typealias Fetch = @Sendable (_ staging: URL) async throws -> URL

    /// Holds each item's staging folder. Whatever an earlier launch left here is cleared on first use.
    private static let stagingRoot: URL = {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        return root
    }()

    private(set) var state = DownloadQueueState()
    private var fetchers: [String: Fetch] = [:]
    private var importer: ImportController?
    private var context: ModelContext?
    private var running: [String: Task<Void, Never>] = [:]
    private var backgroundID = UIBackgroundTaskIdentifier.invalid

    func item(_ id: URL) -> DownloadItem? { item(id.absoluteString) }
    func item(_ id: String) -> DownloadItem? { state.items.first { $0.id == id } }

    func add(_ entries: [OPDSEntry], series: String, source: ServerSource, importer: ImportController, context: ModelContext) {
        let items = entries.compactMap { entry -> (DownloadItem, Fetch)? in
            guard let acquisition = entry.downloadAcquisition else { return nil }
            let item = DownloadItem(
                id: acquisition.url.absoluteString, title: entry.title, series: series,
                fileExtension: acquisition.fileExtension
            )
            return (item, Self.serverFetch(acquisition.url, source: source, item: item))
        }
        enqueue(items, importer: importer, context: context)
    }

    func add(_ books: [KomgaBook], series: String, api: KomgaAPI, source: ServerSource, importer: ImportController, context: ModelContext) {
        let items = books.compactMap { book -> (DownloadItem, Fetch)? in
            guard let url = api.file(book: book.id) else { return nil }
            let item = DownloadItem(id: url.absoluteString, title: book.title, series: series, fileExtension: book.fileExtension)
            return (item, Self.serverFetch(url, source: source, item: item))
        }
        enqueue(items, importer: importer, context: context)
    }

    /// Chapters of an external source: the package fetches each page, and the importer gets them as a folder.
    func add(_ chapters: [ExternalChapter], series: String, pkg: String, source: Int, importer: ImportController, context: ModelContext) {
        let items = chapters.map { chapter -> (DownloadItem, Fetch) in
            let item = DownloadItem(id: ExternalChapterDownload.id(pkg: pkg, source: source, chapter: chapter),
                                    title: chapter.name, series: series, fileExtension: "")
            return (item, { try await ExternalChapterDownload.fetch(pkg: pkg, source: source, chapter: chapter, title: item.fileStem, staging: $0) })
        }
        enqueue(items, importer: importer, context: context)
    }

    private static func serverFetch(_ url: URL, source: ServerSource, item: DownloadItem) -> Fetch {
        { try await ServerClient.download(url, source: source, name: item.fileStem + "." + item.fileExtension, into: $0) }
    }

    private func enqueue(_ items: [(DownloadItem, Fetch)], importer: ImportController, context: ModelContext) {
        self.importer = importer
        self.context = context
        for (item, fetch) in items { fetchers[item.id] = fetch }
        state.add(items.map(\.0))
        pump()
    }

    func pause() {
        state.pause()
        for task in running.values { task.cancel() }
        running = [:]
        letSleep()
    }

    func resume() {
        state.resume()
        pump()
    }

    func retry(_ id: String) {
        state.retry(id)
        pump()
    }

    /// Starts every waiting item. The background session decides how many transfers run at once.
    private func pump() {
        guard let importer, let context else { return }
        while let item = state.startNext() {
            guard let fetch = fetchers[item.id] else {
                state.fail(item.id, "Missing download address.")
                continue
            }
            running[item.id] = Task { await run(item, fetch, importer: importer, context: context) }
        }
        if !running.isEmpty { stayAwake() }
    }

    private func run(_ item: DownloadItem, _ fetch: Fetch, importer: ImportController, context: ModelContext) async {
        let staging = Self.stagingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        do {
            let file = try await fetch(staging)
            try Task.checkCancellation()
            // The transfer may have finished while the app was suspended; ask for time to import before it is suspended again.
            stayAwake()
            let added = await importer.importFiles([SecurityScope(file)], context: context, series: item.series)
            try Task.checkCancellation()
            if added { state.finish(item.id) } else { state.fail(item.id, "Couldn't import this file.") }
        } catch {
            // A pause already put the item back to waiting.
            if Task.isCancelled { return }
            state.fail(item.id, error.localizedDescription)
        }
        running[item.id] = nil
        if running.isEmpty { letSleep() }
    }

    /// Keeps the app running for the time iOS grants in the background: enough to prepare chapters and import finished ones.
    private func stayAwake() {
        guard backgroundID == .invalid else { return }
        backgroundID = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.letSleep() }
        }
    }

    private func letSleep() {
        guard backgroundID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundID)
        backgroundID = .invalid
    }
}
