import ReaderCore
import SwiftData
import SwiftUI

struct StatisticsView: View {
    @Query private var comics: [ComicRecord]

    private var stats: ReadingStats {
        ReadingStats(comics.map {
            .init(title: $0.title, pageCount: $0.pageCount, lastPage: $0.lastPage, lastReadAt: $0.lastReadAt)
        })
    }

    var body: some View {
        let stats = stats
        Group {
            if stats.isEmpty {
                ContentUnavailableView(
                    "No reading yet",
                    systemImage: "chart.bar",
                    description: Text("Open a comic and your statistics will show up here.")
                )
            } else {
                ThemedList {
                    Section("Library") {
                        row("Comics in library", stats.total)
                        row("Started", stats.started)
                        row("In progress", stats.inProgress)
                        row("Finished", stats.finished)
                        row("Pages read (approx.)", stats.pagesRead)
                    }
                    Section("Recently") {
                        row("Read in the last 7 days", stats.readLast7Days)
                        row("Read in the last 30 days", stats.readLast30Days)
                    }
                    Section("Most recently read") {
                        ForEach(stats.recent, id: \.title) { comic in
                            HStack {
                                Text(comic.title).lineLimit(2)
                                Spacer()
                                Text((comic.lastReadAt ?? .now).formatted(.relative(presentation: .numeric)))
                                    .foregroundStyle(Theme.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .themedPage()
        .navigationTitle("Statistics")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: LocalizedStringKey, _ value: Int) -> some View {
        LabeledContent(title) { Text(value, format: .number).monospacedDigit() }
            .accessibilityElement(children: .combine)
    }
}
