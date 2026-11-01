import Foundation
import ReaderCore
import SwiftData
import SwiftUI

/// Holds a security-scoped URL open from the moment the file picker returns
/// until the copy into the sandbox finishes.
final class SecurityScope: @unchecked Sendable {
    let url: URL
    private let started: Bool
    private let lock = NSLock()
    private var closed = false

    init(_ url: URL) {
        self.url = url
        started = url.startAccessingSecurityScopedResource()
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard started, !closed else { return }
        closed = true
        url.stopAccessingSecurityScopedResource()
    }
}

@MainActor
@Observable
final class ImportController {
    var showPicker = false
    var isImporting = false
    /// False while a quiet import runs: the download queue shows its own progress, and a card that
    /// flashes up for every chapter is just noise.
    var showsProgress = false
    var title = ""
    var done = 0
    var total = 0
    var item = 0
    var itemCount = 0
    var alertTitle = "Import"
    var alertMessage: String?

    private struct ImportJob {
        var tokens: [SecurityScope]
        var deleteInboxCopies: Bool
        var series: String?
        var quiet = false
        var completion: CheckedContinuation<Bool, Never>?
    }

    private var queue: [ImportJob] = []

    /// Blocked only while the progress card is up. Behind a quiet import, picked files wait their turn.
    func requestPicker() {
        guard !showsProgress else { return }
        showPicker = true
    }

    /// True when this import added at least one comic. Waits its turn if another import is running.
    /// `quiet` skips the progress card, for callers that show progress themselves.
    @discardableResult
    func importFiles(_ tokens: [SecurityScope], context: ModelContext, series: String? = nil, quiet: Bool = false) async -> Bool {
        await enqueue(ImportJob(tokens: tokens, deleteInboxCopies: false, series: series, quiet: quiet), context: context)
    }

    /// File handed over by iOS because this app is registered for ZIP and CBZ.
    /// The security scope is already started. A copy that iOS placed in
    /// Documents/Inbox is removed after it has been copied into the library.
    func importOpenedFile(_ token: SecurityScope, context: ModelContext) async {
        await enqueue(ImportJob(tokens: [token], deleteInboxCopies: true, series: nil), context: context)
    }

    @discardableResult
    private func enqueue(_ job: ImportJob, context: ModelContext) async -> Bool {
        if isImporting {
            return await withCheckedContinuation { continuation in
                var queued = job
                queued.completion = continuation
                queue.append(queued)
            }
        }
        var first = false
        var next: ImportJob? = job
        while let current = next {
            let accepted = await runImport(current.tokens, context: context, series: current.series, quiet: current.quiet)
            if current.completion == nil { first = accepted }
            current.completion?.resume(returning: accepted)
            if accepted, current.deleteInboxCopies {
                for token in current.tokens {
                    InboxCopy.remove(token.url)
                }
            }
            next = queue.isEmpty ? nil : queue.removeFirst()
        }
        return first
    }

    private func runImport(_ tokens: [SecurityScope], context: ModelContext, series: String?, quiet: Bool) async -> Bool {
        defer { tokens.forEach { $0.close() } }
        let urls = tokens.map(\.url)
        guard !urls.isEmpty else { return false }

        isImporting = true
        showsProgress = !quiet
        title = "Copying"
        done = 0
        total = 0
        item = 0
        itemCount = urls.count
        defer {
            isImporting = false
            showsProgress = false
        }

        let inbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReaderImport-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: inbox) }
        let libraryRoot = LibraryFiles.root()
        let fallbackDate = Date.now.formatted(date: .abbreviated, time: .omitted)
        // PDF pages render at this screen's real pixel size, so they match Files at 1x.
        let screen = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.nativeBounds.size ?? .zero
        let pdfLongSide = max(ComicImporter.pdfPageLongSide, screen.width, screen.height)
        let novels = Labs.novelsEnabled()

        let batch: ImportBatch
        do {
            let staged = try await Task.detached {
                try ComicImporter.stage(urls, inbox: inbox)
            }.value
            let (stream, continuation) = AsyncStream.makeStream(of: ImportEvent.self)
            let progressTask = Task { @MainActor in
                for await event in stream {
                    self.title = event.title
                    self.done = event.done
                    self.total = event.total
                    self.item = event.item
                    self.itemCount = event.itemCount
                }
            }
            batch = await Task.detached {
                let result = ComicImporter.build(
                    staged: staged,
                    libraryRoot: libraryRoot,
                    fallbackDate: fallbackDate,
                    pdfLongSide: pdfLongSide,
                    novels: novels
                ) { event in
                    continuation.yield(event)
                }
                continuation.finish()
                return result
            }.value
            await progressTask.value
        } catch {
            alertTitle = "Couldn't import"
            alertMessage = error.localizedDescription
            return false
        }

        for comic in batch.comics {
            let record = ComicRecord(
                id: comic.id,
                title: comic.title,
                pageCount: comic.pageCount,
                coverFileName: comic.coverFileName,
                sourceRaw: comic.sourceRaw,
                addedAt: .now,
                modeRaw: comic.modeRaw
            )
            record.seriesName = series
            record.contentTypeRaw = comic.contentTypeRaw
            context.insert(record)
        }
        try? context.save()

        guard !batch.comics.isEmpty else {
            if !batch.errors.isEmpty {
                alertTitle = "Couldn't import"
                let body = batch.errors.joined(separator: "\n")
                alertMessage = body.count > 1_200 ? String(body.prefix(1_200)) + "…" : body
            }
            return false
        }
        guard !batch.errors.isEmpty else { return true }
        alertTitle = "Imported \(batch.comics.count), some files were skipped"
        let body = batch.errors.joined(separator: "\n")
        alertMessage = body.count > 1_200 ? String(body.prefix(1_200)) + "…" : body
        return true
    }
}

/// A file iOS copied into this app's Documents/Inbox when the user opened it in Reader.
enum InboxCopy {
    static func remove(_ url: URL) {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let file = url.resolvingSymlinksInPath().standardizedFileURL
        let prefix = inbox.path.hasSuffix("/") ? inbox.path : inbox.path + "/"
        guard file.path.hasPrefix(prefix) else { return }
        try? FileManager.default.removeItem(at: file)
    }
}

struct ImportProgressOverlay: View {
    var controller: ImportController

    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                Text("Importing")
                    .font(.headline)
                Text(controller.title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                ProgressView(
                    value: controller.total > 0 ? Double(controller.done) : nil,
                    total: controller.total > 0 ? Double(max(controller.total, 1)) : 1
                )
                if controller.itemCount > 1 {
                    Text("Item \(controller.item) of \(controller.itemCount)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .frame(maxWidth: 320)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Importing \(controller.title)")
        .accessibilityAddTraits(.updatesFrequently)
    }
}
