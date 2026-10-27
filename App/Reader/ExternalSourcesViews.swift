import ReaderCore
import SwiftData
import SwiftUI

enum ExternalSources {
    static let noticeKey = "externalSourcesNoticeAccepted"
    static let adultKey = "externalSourcesShowAdult"

    /// Fetches off the main actor with a 20 second limit; failures surface as `ExternalRepoError`.
    static func load(_ url: URL) async throws -> ExternalRepo {
        try await ExternalRepoParser.load(from: url) { link in
            var request = URLRequest(url: link)
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return data
        }
    }

    static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
}

struct ExternalSourcesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ExternalRepoRecord.addedAt) private var repos: [ExternalRepoRecord]
    @AppStorage(ExternalSources.noticeKey) private var accepted = false
    @AppStorage(ExternalSources.adultKey) private var showAdult = false
    @State private var showNotice = false
    @State private var adding = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if repos.isEmpty {
                ContentUnavailableView {
                    Label("No Repositories Added", systemImage: "books.vertical")
                } description: {
                    Text("Add a repository link to install external sources.")
                } actions: {
                    Button("Add Repository", action: add).buttonStyle(.borderedProminent)
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(repos) { repo in
                        NavigationLink {
                            ExternalRepoDetailView(repo: repo)
                        } label: {
                            HStack {
                                Text(repo.name)
                                Spacer()
                                Text(ExternalSources.count(repo.sourceCount(showAdult: showAdult), "source")).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { repos[$0] }.forEach(context.delete)
                        try? context.save()
                    }
                } header: {
                    Text("Repositories")
                } footer: {
                    Text("Swipe left on a repository to remove it.")
                }
                Section {
                    Toggle("Show 18+ Sources", isOn: $showAdult)
                } footer: {
                    if let checked = repos.compactMap(\.lastRefreshedAt).max() {
                        Text("Checked for updates \(Self.when(checked)).")
                    }
                }
                Section {
                    Button("Add Repository", action: add)
                }
            }
        }
        .navigationTitle("External Sources")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: add) { Image(systemName: "plus") }
                    .accessibilityLabel("Add")
                    .accessibilityIdentifier("addRepoToolbar")
            }
        }
        .refreshable { await refresh() }
        .alert("", isPresented: $showNotice) {
            Button("Cancel", role: .cancel) {}
            Button("I Understand") {
                accepted = true
                adding = true
            }
        } message: {
            Text("External sources are made by third parties. You are responsible for what you add and read.")
        }
        .alert("Couldn’t Refresh", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
        .sheet(isPresented: $adding) { AddRepositoryView(existing: Set(repos.map(\.url))) }
    }

    private func add() {
        if accepted { adding = true } else { showNotice = true }
    }

    private func refresh() async {
        var failure: Error?
        for repo in repos {
            guard let url = URL(string: repo.url) else { continue }
            do { repo.apply(try await ExternalSources.load(url)) } catch { failure = error }
        }
        try? context.save()
        if let failure { errorMessage = failure.localizedDescription }
    }

    /// "today at 9:12 AM", or the date when older.
    private static func when(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(date) ? "today at \(time)" : "on \(date.formatted(date: .abbreviated, time: .omitted))"
    }
}

struct AddRepositoryView: View {
    let existing: Set<String>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var link = ""
    @State private var found: ExternalRepo?
    @State private var error: String?
    @State private var loading = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Repository link", text: $link)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .focused($focused)
                            .accessibilityIdentifier("repoLinkField")
                            .onSubmit { Task { await fetch() } }
                        PasteButton(payloadType: String.self) { strings in
                            guard let text = strings.first else { return }
                            Task { @MainActor in
                                link = text
                                await fetch()
                            }
                        }
                        .labelStyle(.titleOnly)
                        .buttonBorderShape(.capsule)
                    }
                    if loading { ProgressView() }
                    if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("repoError") }
                } footer: {
                    Text("Paste the link to a repo.json or index file.")
                }
                if let found {
                    Section {
                        LabeledContent("Name", value: found.name)
                        LabeledContent("Contents") {
                            Text("\(ExternalSources.count(found.sourceCount(includeNSFW: true), "source")) · \(ExternalSources.count(found.languages(includeNSFW: true).count, "language"))")
                        }
                        if !found.fingerprint.isEmpty {
                            LabeledContent("Signing key") {
                                Text(ExternalRepo.shortFingerprint(found.fingerprint)).font(.footnote.monospaced())
                            }
                        }
                    } header: {
                        Text("Found")
                    } footer: {
                        Text("Every source is checked against this signing key before it installs.")
                    }
                }
            }
            .navigationTitle("Add Repository")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        if let found {
                            context.insert(ExternalRepoRecord(repo: found))
                            try? context.save()
                        }
                        dismiss()
                    } label: { Image(systemName: "checkmark") }
                        .disabled(found == nil)
                        .accessibilityLabel("Add")
                        .accessibilityIdentifier("confirmRepo")
                }
            }
        }
        .onAppear { focused = true }
    }

    private func fetch() async {
        found = nil
        error = nil
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil else {
            error = "Enter a valid link."
            return
        }
        guard !existing.contains(url.absoluteString) else {
            error = "That repository is already added."
            return
        }
        loading = true
        defer { loading = false }
        do { found = try await ExternalSources.load(url) } catch { self.error = error.localizedDescription }
    }
}

struct ExternalRepoDetailView: View {
    let repo: ExternalRepoRecord
    @Environment(\.modelContext) private var context
    @AppStorage(ExternalSources.adultKey) private var showAdult = false
    @State private var loaded: ExternalRepo?
    @State private var error: String?
    @State private var language: String?

    var body: some View {
        List {
            if let loaded {
                let languages = loaded.languages(includeNSFW: showAdult)
                if languages.count > 1 {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                chip("All", tag: nil)
                                ForEach(languages, id: \.self) { chip($0.uppercased(), tag: $0) }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                    }
                }
                Section {
                    ForEach(loaded.visible(includeNSFW: showAdult).filter { language == nil || $0.languages.contains(language!) }) { item in
                        HStack(spacing: 12) {
                            Text(String(item.name.prefix(1)).uppercased())
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .background(Theme.indigo, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading) {
                                Text(item.name)
                                Text([item.languageLabel, item.versionName].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Install") {}.buttonStyle(.bordered).controlSize(.small).disabled(true)
                        }
                    }
                }
            } else if let error {
                ContentUnavailableView("Couldn’t Load", systemImage: "wifi.exclamationmark", description: Text(error))
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(repo.name).font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .task {
            guard let url = URL(string: repo.url) else { return }
            do {
                let fresh = try await ExternalSources.load(url)
                loaded = fresh
                repo.apply(fresh)
                try? context.save()
            } catch { self.error = error.localizedDescription }
        }
    }

    private var subtitle: String {
        let count = loaded?.sourceCount(includeNSFW: showAdult) ?? repo.sourceCount(showAdult: showAdult)
        let day = repo.lastRefreshedAt.map { Calendar.current.isDateInToday($0) ? "today" : $0.formatted(date: .abbreviated, time: .omitted) }
        return [ExternalSources.count(count, "source"), day.map { "Refreshed \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    private func chip(_ title: String, tag: String?) -> some View {
        Button(title) { language = tag }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .foregroundStyle(language == tag ? Color.white : Color.primary)
            .background(language == tag ? Theme.indigo : Color(.secondarySystemFill), in: Capsule())
            .buttonStyle(.plain)
    }
}
