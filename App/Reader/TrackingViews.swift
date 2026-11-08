import AuthenticationServices
import ReaderCore
import SwiftUI

/// More > Tracking: sign in to each service.
struct TrackingView: View {
    @Environment(Trackers.self) private var trackers
    @Environment(\.webAuthenticationSession) private var webAuth
    @State private var errorMessage: String?

    var body: some View {
        ThemedList {
            ForEach(trackers.all, id: \.service) { tracking in
                Section {
                    HStack {
                        Text(tracking.service.name)
                        Spacer()
                        if tracking.isSignedIn { Text("Signed in").foregroundStyle(Theme.secondary) }
                    }
                    if tracking.isSignedIn {
                        Button("Sign out", role: .destructive) { tracking.signOut() }
                            .accessibilityIdentifier("signOut-\(tracking.service.rawValue)")
                    } else {
                        Button("Sign in") { Task { await signIn(tracking) } }
                            .accessibilityIdentifier("signIn-\(tracking.service.rawValue)")
                    }
                } footer: {
                    if tracking.isSignedIn {
                        Text("Finished chapters of linked series update your \(tracking.service.name) progress. Incognito mode pauses this.")
                    } else {
                        Text("Sign in to link series and sync your reading progress.")
                    }
                }
            }
        }
        .navigationTitle("Tracking")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn't sign in", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func signIn(_ tracking: TrackingController) async {
        do {
            try await tracking.signIn(using: webAuth)
        } catch ASWebAuthenticationSessionError.canceledLogin {
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Link a series on each service (or unlink the current match). `novel` searches the services for light novels.
struct TrackingSheet: View {
    let series: String
    var novel = false
    @Environment(Trackers.self) private var trackers
    @Environment(\.dismiss) private var dismiss
    @State private var service: TrackingService?

    var body: some View {
        let selected = trackers.all.first { $0.service == service } ?? trackers.all.first { $0.isSignedIn } ?? trackers.aniList
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Service", selection: Binding(get: { selected.service }, set: { service = $0 })) {
                    ForEach(TrackingService.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding([.horizontal, .bottom])
                TrackingServiceList(series: series, novel: novel, tracking: selected).id(selected.service)
            }
            .themedPage()
            .navigationTitle("Tracking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Search one service for a series and link it (or unlink the current match).
private struct TrackingServiceList: View {
    let series: String
    let novel: Bool
    let tracking: TrackingController
    @State private var query: String
    @State private var results: [TrackerEntry] = []
    @State private var searching = false
    @State private var errorMessage: String?

    init(series: String, novel: Bool, tracking: TrackingController) {
        self.series = series
        self.novel = novel
        self.tracking = tracking
        _query = State(initialValue: series)
    }

    var body: some View {
        Group {
            if !tracking.isSignedIn {
                ContentUnavailableView("Sign in to \(tracking.service.name)", systemImage: "person.crop.circle.badge.questionmark",
                                       description: Text("Sign in from More > Tracking to link this series."))
            } else if let link = tracking.link(series: series) {
                ThemedList {
                    Section("Linked to") { entryRow(link.entry, linked: true) }
                    Section {
                        Button("Unlink", role: .destructive) { tracking.setLink(series: series, entry: nil) }
                    }
                }
            } else {
                ThemedList {
                    if let errorMessage { Text(errorMessage).foregroundStyle(Theme.secondary) }
                    ForEach(results, id: \.id) { entry in
                        Button { tracking.setLink(series: series, entry: entry) } label: { entryRow(entry, linked: false) }
                            .buttonStyle(.plain)
                    }
                }
                .overlay {
                    if searching { ProgressView() } else if results.isEmpty && errorMessage == nil {
                        ContentUnavailableView.search(text: query)
                    }
                }
                .searchable(text: $query, prompt: "Search \(tracking.service.name)")
                .onSubmit(of: .search) { Task { await search() } }
                .task { await search() }
            }
        }
    }

    private func entryRow(_ entry: TrackerEntry, linked: Bool) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: entry.coverURL) { $0.resizable().scaledToFill() } placeholder: { Rectangle().fill(.quaternary) }
                .frame(width: 44, height: 66)
                .clipShape(RoundedRectangle(cornerRadius: Theme.thumbRadius, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.body).lineLimit(2)
                let count = entry.totalChapters.map { "\($0) chapters" } ?? "Ongoing"
                Text(entry.format == .novel ? "Novel, \(count)" : count).font(.subheadline).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
            if linked { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).accessibilityHidden(true) }
        }
        .contentShape(Rectangle())
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard let client = tracking.client, !text.isEmpty else { return }
        searching = true
        errorMessage = nil
        defer { searching = false }
        do { results = try await client.search(text, novels: novel) } catch { errorMessage = "Couldn't search \(tracking.service.name). \(error.localizedDescription)" }
    }
}
