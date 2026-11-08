import ReaderCore
import SwiftData
import SwiftUI

struct DownloadsView: View {
    @Environment(DownloadQueue.self) private var queue
    @Query private var comics: [ComicRecord]
    @State private var storage: [SeriesStorage] = []

    struct SeriesStorage: Identifiable {
        var name: String
        var count: Int
        var bytes: Int64
        var id: String { name }
    }

    var body: some View {
        ThemedList {
            if !queue.state.items.isEmpty {
                Section("Queue") {
                    ForEach(queue.state.items) { item in
                        row(item)
                    }
                }
            }
            Section {
                ForEach(storage) { series in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(series.name)
                            Text("\(series.count) \(series.count == 1 ? "comic" : "comics")")
                                .font(.subheadline)
                                .foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        Text(series.bytes.formatted(.byteCount(style: .file)))
                            .foregroundStyle(Theme.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("storage-\(series.name)")
                }
            } header: {
                Text("Storage")
            } footer: {
                if storage.isEmpty { Text("Comics you add to the library show up here, grouped by series.") }
            }
        }
        .navigationTitle("Download queue")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if queue.state.hasWork || queue.state.isPaused {
                ToolbarItem(placement: .primaryAction) {
                    Button(queue.state.isPaused ? "Resume" : "Pause") {
                        if queue.state.isPaused { queue.resume() } else { queue.pause() }
                    }
                }
            }
        }
        .task(id: comics.map(\.id)) { await measure() }
    }

    @ViewBuilder
    private func row(_ item: DownloadItem) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).lineLimit(2)
                Text(item.series).font(.subheadline).foregroundStyle(Theme.secondary)
                if case .failed(let message) = item.state {
                    Text(message).font(.footnote).foregroundStyle(Theme.destructive)
                }
                if item.state == .downloading, let progress = item.progress {
                    ProgressView(value: progress.fraction)
                        .tint(Theme.accent)
                        .padding(.top, 4)
                        .accessibilityLabel("Pages downloaded")
                        .accessibilityValue("\(progress.done) of \(progress.total)")
                }
            }
            Spacer()
            switch item.state {
            case .waiting: Text(queue.state.isPaused ? "Paused" : "Waiting").foregroundStyle(Theme.secondary)
            case .downloading:
                if let progress = item.progress {
                    Text("\(progress.done) / \(progress.total)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.secondary)
                        .accessibilityHidden(true)
                } else {
                    ProgressView()
                }
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.secondary).accessibilityLabel("Done")
            case .failed: Button("Try again") { queue.retry(item.id) }.buttonStyle(.borderless)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func measure() async {
        let found = comics.map { ($0.seriesName ?? "Other", $0.id) }
        let sizes = await Task.detached {
            found.map { DiskUsage.bytes(at: LibraryFiles.directory(id: $0.1)) }
        }.value
        var grouped: [String: SeriesStorage] = [:]
        for (entry, bytes) in zip(found, sizes) {
            var row = grouped[entry.0] ?? SeriesStorage(name: entry.0, count: 0, bytes: 0)
            row.count += 1
            row.bytes += bytes
            grouped[entry.0] = row
        }
        storage = grouped.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
