import ReaderCore
import SwiftData
import SwiftUI

extension OPDSEntry {
    /// What a download of this entry fetches: the archive if there is one, then a PDF, else a single image.
    var downloadAcquisition: OPDSAcquisition? {
        acquisitions.first { $0.kind == .archive } ?? acquisitions.first { $0.kind == .pdf }
            ?? acquisitions.first { $0.kind == .image }
            ?? (Labs.novelsEnabled() ? acquisitions.first { $0.kind == .epub } : nil)
    }
}

/// Runs queued downloads one at a time and hands each file to the importer.
@MainActor
@Observable
final class DownloadQueue {
    /// Tells the queue how many pages of the running item are saved, out of how many.
    typealias Report = @Sendable (_ done: Int, _ total: Int) -> Void
    /// Produces the file or folder the importer gets for one item, reporting page progress where it can.
    typealias Fetch = @Sendable (_ report: @escaping Report) async throws -> URL

    private(set) var state = DownloadQueueState()
    private var fetchers: [String: Fetch] = [:]
    private var importer: ImportController?
    private var context: ModelContext?
    private var task: Task<Void, Never>?
    private var backgroundID = UIBackgroundTaskIdentifier.invalid
    private var suspendedByBackground = false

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
            return (item, { report in
                try await ExternalChapterDownload.fetch(pkg: pkg, source: source, chapter: chapter, title: item.fileStem, progress: report)
            })
        }
        enqueue(items, importer: importer, context: context)
    }

    private static func serverFetch(_ url: URL, source: ServerSource, item: DownloadItem) -> Fetch {
        // shortcut: a single file has no pages to count, so its row keeps the spinner.
        { _ in try await ServerClient.download(url, source: source, name: item.fileStem + "." + item.fileExtension) }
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
        task?.cancel()
        task = nil
    }

    func resume() {
        state.resume()
        pump()
    }

    func retry(_ id: String) {
        state.retry(id)
        pump()
    }

    /// Keeps going for the few seconds iOS grants after the app is backgrounded, then pauses cleanly.
    // shortcut: a URLSession background configuration would keep downloading while suspended; upgrade when big files matter.
    func enteredBackground() {
        guard state.hasWork, !state.isPaused, backgroundID == .invalid else { return }
        backgroundID = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated {
                self?.suspendedByBackground = true
                self?.pause()
                self?.endBackgroundTask()
            }
        }
    }

    func enteredForeground() {
        endBackgroundTask()
        if suspendedByBackground {
            suspendedByBackground = false
            resume()
        }
    }

    private func endBackgroundTask() {
        guard backgroundID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundID)
        backgroundID = .invalid
    }

    private func pump() {
        guard task == nil, let importer, let context else { return }
        task = Task {
            while !Task.isCancelled, let item = state.startNext() {
                guard let fetch = fetchers[item.id] else {
                    state.fail(item.id, "Missing download address.")
                    continue
                }
                let id = item.id
                // The queue lives as long as the app, so holding it here is fine.
                let report: Report = { done, total in
                    Task { @MainActor in self.state.progress(id, done: done, total: total) }
                }
                do {
                    let file = try await fetch(report)
                    try Task.checkCancellation()
                    // shortcut: the temp file is left for the system to purge.
                    let added = await importer.importFiles([SecurityScope(file)], context: context, series: item.series, quiet: true)
                    if Task.isCancelled { break }
                    if added { state.finish(item.id) } else { state.fail(item.id, "Couldn't import this file.") }
                } catch {
                    if Task.isCancelled { break }
                    state.fail(item.id, error.localizedDescription)
                }
            }
            // A pause starts its own task, so only clear the handle if it is still this one.
            if !Task.isCancelled {
                task = nil
                endBackgroundTask()
            }
        }
    }
}
