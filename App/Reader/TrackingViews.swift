import AuthenticationServices
import ReaderCore
import SwiftUI

/// More > Tracking: AniList sign-in.
struct TrackingView: View {
    @Environment(TrackingController.self) private var tracking
    @Environment(\.webAuthenticationSession) private var webAuth
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                HStack {
                    Label { Text("AniList") } icon: { IconTile(systemName: "chart.line.uptrend.xyaxis", color: .blue) }
                    Spacer()
                    if tracking.isSignedIn { Text("Signed in").foregroundStyle(.secondary) }
                }
                if tracking.isSignedIn {
                    Button("Sign Out", role: .destructive) { tracking.signOut() }
                } else {
                    Button("Sign In") { Task { await signIn() } }
                        .disabled(!tracking.isConfigured)
                }
            } footer: {
                if tracking.isSignedIn {
                    Text("Finished chapters of linked series update your AniList progress. Incognito mode pauses this.")
                } else if tracking.isConfigured {
                    Text("Sign in to link series and sync your reading progress.")
                } else {
                    Text("Tracking needs this app's AniList client to be configured before you can sign in.")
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

    private func signIn() async {
        guard let url = tracking.authorizeURL else { return }
        do {
            let callback = try await webAuth.authenticate(using: url, callbackURLScheme: TrackingController.callbackScheme)
            if !tracking.signIn(callbackURL: callback) { errorMessage = "AniList didn't return a sign-in token." }
        } catch ASWebAuthenticationSessionError.canceledLogin {
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Search AniList for a series and link it (or unlink the current match).
struct TrackingSheet: View {
    let series: String
    @Environment(TrackingController.self) private var tracking
    @Environment(\.dismiss) private var dismiss
    @State private var query: String
    @State private var results: [TrackerEntry] = []
    @State private var searching = false
    @State private var errorMessage: String?

    init(series: String) {
        self.series = series
        _query = State(initialValue: series)
    }

    var body: some View {
        NavigationStack {
            Group {
                if !tracking.isSignedIn {
                    ContentUnavailableView("Sign In to AniList", systemImage: "person.crop.circle.badge.questionmark",
                                           description: Text("Sign in from More > Tracking to link this series."))
                } else if let link = tracking.link(series: series) {
                    List {
                        Section("Linked to") { entryRow(link.entry, linked: true) }
                        Section {
                            Button("Unlink", role: .destructive) { tracking.setLink(series: series, entry: nil) }
                        }
                    }
                } else {
                    List {
                        if let errorMessage { Text(errorMessage).foregroundStyle(.secondary) }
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
                    .searchable(text: $query, prompt: "Search AniList")
                    .onSubmit(of: .search) { Task { await search() } }
                    .task { await search() }
                }
            }
            .navigationTitle("Tracking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func entryRow(_ entry: TrackerEntry, linked: Bool) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: entry.coverURL) { $0.resizable().scaledToFill() } placeholder: { Rectangle().fill(.quaternary) }
                .frame(width: 44, height: 66)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.body).lineLimit(2)
                Text(entry.totalChapters.map { "\($0) chapters" } ?? "Ongoing").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if linked { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).accessibilityHidden(true) }
        }
        .contentShape(Rectangle())
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard let client = tracking.client, !text.isEmpty else { return }
        searching = true
        errorMessage = nil
        defer { searching = false }
        do { results = try await client.search(text) } catch { errorMessage = "Couldn't search AniList. \(error.localizedDescription)" }
    }
}
