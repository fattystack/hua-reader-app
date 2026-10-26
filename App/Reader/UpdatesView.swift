import ReaderCore
import SwiftData
import SwiftUI

struct UpdatesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \UpdateRecord.foundAt, order: .reverse) private var updates: [UpdateRecord]
    @Query private var servers: [ServerRecord]
    @AppStorage(ChapterAlerts.checkedAtKey) private var checkedAt = 0.0

    var body: some View {
        NavigationStack {
            Group {
                if updates.isEmpty {
                    ScrollView {
                        ContentUnavailableView {
                            Label { Text("No updates") } icon: { Image(systemName: "bell").foregroundStyle(Theme.indigo) }
                        } description: {
                            Text("New chapters from your servers will appear here. Pull down to check now.")
                        }
                        .containerRelativeFrame(.vertical)
                    }
                } else {
                    List {
                        if checkedAt > 0 {
                            Text(checkedText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                        }
                        ForEach(UpdateFeed.groupByDay(updates, date: \.foundAt), id: \.day) { group in
                            Section {
                                ForEach(group.items) { row($0) }
                            } header: {
                                Text(dayTitle(group.day))
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .refreshable { _ = await ChapterAlerts.refresh(container: modelContext.container, notify: false) }
            .navigationTitle("Updates")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: OPDSLocation.self) { OPDSFeedView(location: $0) }
            .navigationDestination(for: OPDSBook.self) { OPDSBookView(book: $0) }
            .komgaDestinations()
        }
    }

    private var checkedText: String {
        let date = Date(timeIntervalSince1970: checkedAt)
        if Date.now.timeIntervalSince(date) < 60 { return "Checked just now" }
        return "Checked " + date.formatted(.relative(presentation: .named, unitsStyle: .wide))
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.month(.abbreviated).day())
    }

    @ViewBuilder
    private func row(_ update: UpdateRecord) -> some View {
        let server = servers.first { $0.id == update.serverID }
        let content = HStack(spacing: 12) {
            OPDSThumbnail(url: update.thumbnailURL.flatMap(URL.init), source: server?.source ?? ServerSource(id: UUID(), username: ""))
                .frame(width: 48, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(update.seriesTitle).font(.headline).lineLimit(2)
                Text(update.chapterTitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                if !update.serverName.isEmpty {
                    Text(update.serverName).font(.caption).foregroundStyle(Theme.indigo)
                }
            }
        }
        .accessibilityElement(children: .combine)
        if let server, let url = URL(string: server.urlString) {
            switch server.kind {
            case .komga:
                NavigationLink(value: KomgaServer(source: server.source, api: KomgaAPI(base: url), title: server.name)) { content }
            case .opds:
                NavigationLink(value: OPDSLocation(
                    source: server.source, url: update.linkURL.flatMap(URL.init) ?? url, title: update.seriesTitle
                )) { content }
            case .kavita:
                content
            }
        } else {
            content
        }
    }
}
