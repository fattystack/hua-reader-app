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

/// Runs queued downloads one at a time and hands each file to the importer.
@MainActor
@Observable
final class DownloadQueue {
    private(set) var state = DownloadQueueState()
    private var sources: [String: ServerSource] = [:]
    private var importer: ImportController?
    private var context: ModelContext?
    private var task: Task<Void, Never>?
    private var backgroundID = UIBackgroundTaskIdentifier.invalid
    private var suspendedByBackground = false

    func item(_ id: URL) -> DownloadItem? { state.items.first { $0.id == id.absoluteString } }

    func add(_ entries: [OPDSEntry], series: String, source: ServerSource, importer: ImportController, context: ModelContext) {
        let items = entries.compactMap { entry -> (DownloadItem, URL)? in
            guard let acquisition = entry.downloadAcquisition else { return nil }
            return (DownloadItem(
                id: acquisition.url.absoluteString, title: entry.title, series: series,
                fileExtension: acquisition.fileExtension
            ), acquisition.url)
        }
        enqueue(items, source: source, importer: importer, context: context)
    }

    func add(_ books: [KomgaBook], series: String, api: KomgaAPI, source: ServerSource, importer: ImportController, context: ModelContext) {
        let items = books.compactMap { book -> (DownloadItem, URL)? in
            guard let url = api.file(book: book.id) else { return nil }
            return (DownloadItem(id: url.absoluteString, title: book.title, series: series, fileExtension: book.fileExtension), url)
        }
        enqueue(items, source: source, importer: importer, context: context)
    }

    private func enqueue(_ items: [(DownloadItem, URL)], source: ServerSource, importer: ImportController, context: ModelContext) {
        self.importer = importer
        self.context = context
        for (item, url) in items { sources[url.absoluteString] = source }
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
                guard let url = URL(string: item.id), let source = sources[item.id] else {
                    state.fail(item.id, "Missing download address.")
                    continue
                }
                do {
                    let file = try await ServerClient.download(
                        url, source: source, name: item.fileStem + "." + item.fileExtension
                    )
                    try Task.checkCancellation()
                    // shortcut: the temp file is left for the system to purge.
                    let added = await importer.importFiles([SecurityScope(file)], context: context, series: item.series)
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
