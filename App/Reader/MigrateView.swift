import ReaderCore
import SwiftData
import SwiftUI

/// The Sources / Migrate switch shown at the top of Browse.
struct BrowseModePicker: View {
    @Binding var migrating: Bool

    var body: some View {
        Section {
            Picker("Browse", selection: $migrating) {
                Text("Sources").tag(false)
                Text("Migrate").tag(true)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }
}

private struct MigrateSeries: Hashable { let name: String }

/// Library series that came from a server (they carry a series name), ready to move to another source.
struct MigrateView: View {
    @Binding var migrating: Bool
    @Query private var comics: [ComicRecord]

    private var series: [(name: String, count: Int, read: Int)] {
        Dictionary(grouping: comics.filter { !($0.seriesName ?? "").isEmpty }, by: { $0.seriesName! })
            .map { ($0.key, $0.value.count, $0.value.filter { $0.lastReadAt != nil }.count) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
            List {
                BrowseModePicker(migrating: $migrating)
                if series.isEmpty {
                    ContentUnavailableView(
                        "No Server Series", systemImage: "arrow.triangle.swap",
                        description: Text("Download chapters from a Komga or OPDS server and they will show up here.")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(series, id: \.name) { item in
                            NavigationLink(value: MigrateSeries(name: item.name)) {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name)
                                        Text("\(item.count) \(item.count == 1 ? "chapter" : "chapters") · \(item.read) started")
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    IconTile(systemName: "server.rack", color: .green)
                                }
                            }
                        }
                    } header: {
                        Text("In your library")
                    } footer: {
                        Text("Pick a series to move it to another source. Your reading progress is kept.")
                    }
                }
            }
            .navigationDestination(for: MigrateSeries.self) { MigrateTargetView(seriesName: $0.name) }
    }
}

/// Searches the user's sources for a series and moves the library entry to the chosen match.
private struct MigrateTargetView: View {
    let seriesName: String
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ServerRecord.createdAt) private var servers: [ServerRecord]
    @Query private var comics: [ComicRecord]
    @State private var groups: [SearchGroup<BrowseHit>]?
    @State private var chosen: BrowseHit?
    @State private var working = false
    @State private var message: String?
    @State private var succeeded = false

    var body: some View {
        List {
            ForEach(groups ?? [], id: \.id) { group in
                Section(group.name) {
                    if let error = group.error {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    }
                    ForEach(group.items) { hit in
                        Button { chosen = hit } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hit.title).lineLimit(2)
                                if let subtitle = hit.subtitle {
                                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .overlay {
            if groups == nil || working {
                ProgressView()
            } else if groups?.isEmpty == true {
                ContentUnavailableView(
                    "No Matches", systemImage: "magnifyingglass",
                    description: Text("None of your sources has \u{201C}\(SeriesMigration.searchTerm(seriesName))\u{201D}. Your library is unchanged.")
                )
            }
        }
        .navigationTitle(seriesName)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let found = await BrowseSearch.run(SeriesMigration.searchTerm(seriesName), in: servers.compactMap(BrowseSource.init))
            // A single book is not a series, so it is not a migration target.
            groups = found.map { var group = $0; group.items.removeAll { if case .book = $0.route { true } else { false } }; return group }
                .filter { !$0.items.isEmpty || $0.error != nil }
        }
        .confirmationDialog(
            "Move \u{201C}\(seriesName)\u{201D} to \(chosen?.title ?? "")?", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
            titleVisibility: .visible
        ) {
            Button("Migrate") { if let hit = chosen { Task { await migrate(to: hit) } } }
        } message: {
            Text("Chapters are matched by chapter or volume number and keep their reading progress.")
        }
        .alert("Migration", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { if succeeded { dismiss() } }
        } message: {
            Text(message ?? "")
        }
    }

    private func migrate(to hit: BrowseHit) async {
        working = true
        defer { working = false }
        let mine = comics.filter { $0.seriesName == seriesName }.sorted { naturalCompare($0.title, $1.title) < 0 }
        let titles: [String]
        // Stems, as the importer names downloads, so the target series sees these chapters as downloaded.
        do { titles = try await Self.chapterTitles(hit).map(DownloadItem.stem(of:)) } catch {
            message = "Couldn\u{2019}t load the chapters of \(hit.title) (\(error.localizedDescription)). \(seriesName) was kept as it is."
            return
        }
        let pairs = SeriesMigration.match(local: mine.map(\.title), target: titles)
        guard pairs.contains(where: { $0 != nil }) else {
            message = "No chapter of \(hit.title) could be matched by number, so \(seriesName) was kept as it is."
            return
        }
        // A chapter already downloaded from the target keeps its own record; the migrated copy keeps its old title.
        let existing = Set(comics.filter { $0.seriesName == hit.title }.map(\.title))
        var matched = 0
        for (comic, index) in zip(mine, pairs) {
            if let index, !existing.contains(titles[index]) {
                comic.title = titles[index]
                matched += 1
            }
            comic.seriesName = hit.title
        }
        do { try modelContext.save() } catch {
            modelContext.rollback()
            message = "Couldn\u{2019}t save the migration (\(error.localizedDescription)). \(seriesName) was kept as it is."
            return
        }
        succeeded = true
        message = "Moved \(seriesName) to \(hit.title). \(matched) of \(mine.count) chapters matched; reading progress and library entries were kept."
    }

    private static func chapterTitles(_ hit: BrowseHit) async throws -> [String] {
        switch hit.route {
        case .komgaSeries(let route):
            var all: [String] = []
            var page = 0
            while true {
                let result: KomgaPage<KomgaBook> = try await komgaGet(route.server.api.books(series: route.series.id, page: page), source: route.server.source)
                all += result.content.map(\.title)
                if result.last || result.content.isEmpty { return all }
                page += 1
            }
        case .opds(let location):
            var all: [String] = []
            var url: URL? = location.url
            for _ in 0..<10 { // shortcut: first 10 feed pages, upgrade if a catalog pages smaller.
                guard let next = url else { break }
                let feed = try await ServerClient.feed(next, source: location.source)
                all += feed.entries.filter { !$0.acquisitions.isEmpty }.map(\.title)
                url = feed.next
            }
            return all
        default:
            return []
        }
    }
}
