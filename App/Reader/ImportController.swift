import Foundation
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
    var title = ""
    var done = 0
    var total = 0
    var item = 0
    var itemCount = 0
    var alertTitle = "Import"
    var alertMessage: String?

    func requestPicker() {
        guard !isImporting else { return }
        showPicker = true
    }

    func importFiles(_ tokens: [SecurityScope], context: ModelContext) async {
        defer { tokens.forEach { $0.close() } }
        guard !isImporting else { return }
        let urls = tokens.map(\.url)
        guard !urls.isEmpty else { return }

        isImporting = true
        title = "Copying"
        done = 0
        total = 0
        item = 0
        itemCount = urls.count
        defer { isImporting = false }

        let inbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReaderImport-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: inbox) }
        let libraryRoot = LibraryFiles.root()
        let fallbackDate = Date.now.formatted(date: .abbreviated, time: .omitted)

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
                    fallbackDate: fallbackDate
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
            return
        }

        for comic in batch.comics {
            context.insert(
                ComicRecord(
                    id: comic.id,
                    title: comic.title,
                    pageCount: comic.pageCount,
                    coverFileName: comic.coverFileName,
                    sourceRaw: comic.sourceRaw,
                    addedAt: .now,
                    modeRaw: comic.modeRaw
                )
            )
        }
        try? context.save()

        guard !batch.errors.isEmpty else { return }
        let imported = batch.comics.count
        alertTitle = imported > 0 ? "Imported \(imported), some files were skipped" : "Couldn't import"
        let body = batch.errors.joined(separator: "\n")
        alertMessage = body.count > 1_200 ? String(body.prefix(1_200)) + "…" : body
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
