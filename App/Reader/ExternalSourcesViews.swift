import ReaderCore
import SwiftData
import SwiftUI

enum ExternalSources {
    static let noticeKey = "externalSourcesNoticeAccepted"
    static let adultKey = "externalSourcesShowAdult"

    /// A row's footnote, led by a red "18+" (or "Some 18+") when the package has adult content.
    static func detailLine(adult: String?, _ rest: Text) -> Text {
        guard let adult else { return rest.font(.footnote) }
        return Text("\(Text(adult).foregroundStyle(.red).fontWeight(.semibold))\(Text(" · ").foregroundStyle(.secondary))\(rest)").font(.footnote)
    }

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

    /// The Extensions screen's filter: every extension, only novel plugins, or only webtoon / manga sources.
    enum Kind: String, CaseIterable, Identifiable {
        case all, novels, comics
        var id: Self { self }
        var title: String {
            switch self {
            case .all: "All"
            case .novels: "Novels"
            case .comics: "Webtoon / manga"
            }
        }
        var accessibilityTitle: String {
            switch self {
            case .all: "All extensions"
            case .novels: "Novel extensions"
            case .comics: "Webtoon / manga extensions"
            }
        }
        var showsNovels: Bool { self != .comics }
        var showsComics: Bool { self != .novels }
    }
}

struct ExternalSourcesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ExternalRepoRecord.addedAt) private var repos: [ExternalRepoRecord]
    @Query(sort: \InstalledExtensionRecord.name) private var installed: [InstalledExtensionRecord]
    @Query(sort: \InstalledNovelPluginRecord.name) private var installedNovels: [InstalledNovelPluginRecord]
    @AppStorage(Labs.novelsKey) private var novelsOn = false
    @State private var removing: [ExternalRepoRecord] = []
    @AppStorage(ExternalSources.noticeKey) private var accepted = false
    @AppStorage(ExternalSources.adultKey) private var showAdult = false
    @State private var showNotice = false
    @State private var adding = false
    @State private var errorMessage: String?
    @State private var kind: ExternalSources.Kind = .all
    /// Installed rows updating now, by `updateKey`.
    @State private var updating: Set<String> = []
    @State private var updateFailure: String?

    var body: some View {
        List {
            if novelsOn && !shownRepos.isEmpty {
                Section {
                    Picker("Extensions", selection: $kind) {
                        ForEach(ExternalSources.Kind.allCases) { item in
                            Text(item.title).tag(item).accessibilityLabel(item.accessibilityTitle)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityIdentifier("extensionKindPicker")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if shownRepos.isEmpty {
                ContentUnavailableView {
                    Label("No repositories added", systemImage: "books.vertical")
                } description: {
                    Text("Add a repository link to install external sources.")
                } actions: {
                    Button("Add repository", action: add).accentButton()
                }
                .listRowBackground(Color.clear)
            } else {
                if visibleRepos.isEmpty {
                    ContentUnavailableView {
                        Label(kind == .novels ? "No novel repositories" : "No webtoon / manga repositories", systemImage: "books.vertical")
                    } description: {
                        Text("Add a repository link to install \(kind == .novels ? "novel" : "webtoon / manga") sources.")
                    }
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(visibleRepos) { repo in
                            NavigationLink {
                                if repo.isNovelPlugins {
                                    NovelPluginRepoView(repo: repo)
                                } else {
                                    ExternalRepoDetailView(repo: repo)
                                }
                            } label: {
                                HStack {
                                    Text(repo.name)
                                    Spacer()
                                    Text(repo.isNovelPlugins
                                         ? ExternalSources.count(repo.sourceCount, "novel source")
                                         : ExternalSources.count(repo.sourceCount(showAdult: showAdult), "source"))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .onDelete { offsets in
                            let doomed = offsets.map { visibleRepos[$0] }
                            if doomed.contains(where: hasInstalled) { removing = doomed } else { remove(doomed, uninstall: false) }
                        }
                    } header: {
                        Text(repositoriesHeader)
                    } footer: {
                        Text("Swipe left on a repository to remove it.")
                    }
                    .listRowBackground(Theme.groupedRow)
                }
                if shownKind.showsComics && !installed.isEmpty {
                    Section(novelsOn ? "Installed webtoon / manga extensions" : "Installed") {
                        let waiting = installed.filter(\.hasUpdate)
                        if waiting.count > 1 {
                            updateAllRow(waiting.map { record in
                                PendingUpdate(key: Self.updateKey(record), name: record.name) { [pkg = record.pkg] in try await ExternalSources.update(pkg: pkg, in: context) }
                            })
                        }
                        ForEach(installed.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { item in
                            HStack(spacing: 12) {
                                SourceIcon(url: ExternalPackage(item).icon, file: ExternalPackage(item).iconFile, name: item.name)
                                VStack(alignment: .leading) {
                                    Text(item.name)
                                    ExternalSources.detailLine(adult: ExternalSource.adultTag(nsfw: item.nsfw, mixed: item.mixedContent),
                                                               Text(item.hasUpdate ? "Update available · \(item.updateVersionName)" : "Installed · \(item.versionName)")
                                                                   .foregroundStyle(item.hasUpdate ? Theme.accent : .secondary))
                                }
                                Spacer(minLength: 8)
                                if item.hasUpdate {
                                    updateButton(key: Self.updateKey(item), name: item.name) { [pkg = item.pkg] in
                                        try await ExternalSources.update(pkg: pkg, in: context)
                                    }
                                }
                            }
                            // Not while it updates: the install would write the record back as the uninstall removes it.
                            .swipeActions {
                                if !updating.contains(Self.updateKey(item)) {
                                    Button("Uninstall", role: .destructive) { ExternalSources.uninstall(item, in: context) }
                                }
                            }
                            .contextMenu {
                                if !updating.contains(Self.updateKey(item)) {
                                    Button("Uninstall", systemImage: "trash", role: .destructive) { ExternalSources.uninstall(item, in: context) }
                                }
                            }
                        }
                    }
                    .listRowBackground(Theme.groupedRow)
                }
                if novelsOn && shownKind.showsNovels && !installedNovels.isEmpty {
                    Section("Installed novel extensions") {
                        let waiting = installedNovels.filter(\.hasUpdate)
                        if waiting.count > 1 {
                            updateAllRow(waiting.map { record in
                                PendingUpdate(key: Self.updateKey(record), name: record.name) { [id = record.pluginID] in try await NovelPlugins.update(pluginID: id, in: context) }
                            })
                        }
                        ForEach(installedNovels) { item in
                            HStack(spacing: 12) {
                                SourceIcon(url: NovelPluginRepo.webURL(item.iconURL), name: item.name)
                                VStack(alignment: .leading) {
                                    Text(item.name)
                                    Text(item.hasUpdate ? "Update available · \(item.updateVersion)" : [item.lang, "Installed · \(item.version)"].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.footnote)
                                        .foregroundStyle(item.hasUpdate ? Theme.accent : .secondary)
                                }
                                Spacer(minLength: 8)
                                if item.hasUpdate {
                                    updateButton(key: Self.updateKey(item), name: item.name) { [id = item.pluginID] in
                                        try await NovelPlugins.update(pluginID: id, in: context)
                                    }
                                }
                            }
                            .swipeActions {
                                if !updating.contains(Self.updateKey(item)) {
                                    Button("Uninstall", role: .destructive) { NovelPlugins.uninstall(item, in: context) }
                                }
                            }
                            .contextMenu {
                                if !updating.contains(Self.updateKey(item)) {
                                    Button("Uninstall", systemImage: "trash", role: .destructive) { NovelPlugins.uninstall(item, in: context) }
                                }
                            }
                        }
                    }
                    .listRowBackground(Theme.groupedRow)
                }
                Section {
                    if shownKind.showsComics {
                        Toggle("Show 18+ sources", isOn: $showAdult)
                    }
                } footer: {
                    if let checked = shownRepos.compactMap(\.lastRefreshedAt).max() {
                        Text("Checked for updates \(Self.when(checked)).")
                    }
                }
                .listRowBackground(Theme.groupedRow)
                Section {
                    Button("Add repository", action: add)
                }
                .listRowBackground(Theme.groupedRow)
            }
        }
        .themedList()
        .navigationTitle("Extensions")
        .task {
            ExternalSources.pruneMissing(installed, in: context)
            NovelPlugins.pruneMissing(installedNovels, in: context)
        }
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
            Button("I understand") {
                accepted = true
                adding = true
            }
        } message: {
            Text("External sources are made by third parties. You are responsible for what you add and read.")
        }
        .alert("Couldn’t refresh", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
        .alert("Couldn’t update", isPresented: Binding(get: { updateFailure != nil }, set: { if !$0 { updateFailure = nil } })) {
            Button("OK") {}
        } message: {
            Text(updateFailure ?? "")
        }
        .confirmationDialog("Remove repository", isPresented: Binding(get: { !removing.isEmpty }, set: { if !$0 { removing = [] } }), titleVisibility: .visible) {
            Button("Remove and uninstall its sources", role: .destructive) { remove(removing, uninstall: true) }
            Button("Remove, keep installed sources") { remove(removing, uninstall: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Some sources from this repository are installed.")
        }
        .sheet(isPresented: $adding) { AddRepositoryView(existing: Set(repos.map(\.url))) }
    }

    /// Novel plugin repositories are listed only while More > Labs > Light novels is on. They stay stored either way.
    private var shownRepos: [ExternalRepoRecord] { novelsOn ? repos : repos.filter { !$0.isNovelPlugins } }

    /// The filter in effect: All whenever novel sources are hidden.
    private var shownKind: ExternalSources.Kind { novelsOn ? kind : .all }

    /// The shown repositories that match the All / Novels / Webtoon / manga filter.
    private var visibleRepos: [ExternalRepoRecord] {
        switch shownKind {
        case .all: shownRepos
        case .novels: shownRepos.filter(\.isNovelPlugins)
        case .comics: shownRepos.filter { !$0.isNovelPlugins }
        }
    }

    private var repositoriesHeader: String {
        guard novelsOn else { return "Repositories" }
        switch kind {
        case .all: return "All repositories"
        case .novels: return "Novel repositories"
        case .comics: return "Webtoon / manga repositories"
        }
    }

    private func hasInstalled(_ repo: ExternalRepoRecord) -> Bool {
        repo.isNovelPlugins ? installedNovels.contains { $0.repoURL == repo.url } : installed.contains { $0.repoURL == repo.url }
    }

    private func remove(_ doomed: [ExternalRepoRecord], uninstall: Bool) {
        for repo in doomed {
            if uninstall {
                if repo.isNovelPlugins {
                    installedNovels.filter { $0.repoURL == repo.url }.forEach { NovelPlugins.uninstall($0, in: context) }
                } else {
                    installed.filter { $0.repoURL == repo.url }.forEach { ExternalSources.uninstall($0, in: context) }
                }
            }
            context.delete(repo)
        }
        try? context.save()
        removing = []
    }

    private func add() {
        if accepted { adding = true } else { showNotice = true }
    }

    private func refresh() async {
        var failure: Error?
        for repo in shownRepos {
            guard let url = URL(string: repo.url) else { continue }
            do {
                if repo.isNovelPlugins {
                    let items = try await NovelPlugins.loadRepo(url)
                    repo.apply(novelPlugins: items)
                    NovelPlugins.noteUpdates(from: items, repoURL: repo.url, in: context)
                } else {
                    repo.apply(try await ExternalSources.load(url))
                }
            } catch { failure = error }
        }
        try? context.save()
        if let failure { errorMessage = failure.localizedDescription }
    }

    /// An installed row's update: its key in `updating`, the name a failure is reported under, and the work.
    private struct PendingUpdate {
        let key: String
        let name: String
        let run: @MainActor () async throws -> Void
    }

    private static func updateKey(_ record: InstalledExtensionRecord) -> String { "apk:" + record.pkg }
    private static func updateKey(_ record: InstalledNovelPluginRecord) -> String { "novel:" + record.pluginID }

    /// The Update button on a row whose repository lists a newer version, or a spinner while it installs.
    @ViewBuilder
    private func updateButton(key: String, name: String, run: @escaping @MainActor () async throws -> Void) -> some View {
        if updating.contains(key) {
            ProgressView().accessibilityLabel("Updating \(name)")
        } else {
            Button("Update") { startUpdates([PendingUpdate(key: key, name: name, run: run)]) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Update \(name)")
                .accessibilityIdentifier("update-\(key)")
        }
    }

    private func updateAllRow(_ updates: [PendingUpdate]) -> some View {
        Button("Update all (\(updates.count))") { startUpdates(updates) }
            .disabled(updates.allSatisfy { updating.contains($0.key) })
    }

    /// One at a time: installs write the same store, and a failure is reported under its source's name.
    private func startUpdates(_ updates: [PendingUpdate]) {
        let queued = updates.filter { !updating.contains($0.key) }
        guard !queued.isEmpty else { return }
        queued.forEach { updating.insert($0.key) }
        Task {
            var failures: [String] = []
            for update in queued {
                do {
                    try await update.run()
                } catch {
                    failures.append(queued.count > 1 ? "\(update.name): \(error.localizedDescription)" : error.localizedDescription)
                }
                updating.remove(update.key)
            }
            if !failures.isEmpty { updateFailure = failures.joined(separator: "\n") }
        }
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
    /// A novel plugin list (LNReader's plugins.min.json), accepted only while Labs > Light novels is on.
    @State private var foundNovels: (url: URL, items: [NovelPluginItem])?
    @State private var error: String?
    @State private var loading = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ThemedForm {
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
                    Text(Labs.novelsEnabled()
                         ? "Paste the link to a repo.json or index file, or a novel plugin list."
                         : "Paste the link to a repo.json or index file.")
                }
                if let foundNovels {
                    Section {
                        LabeledContent("Name", value: NovelPluginRepo.name(for: foundNovels.url))
                        LabeledContent("Contents") {
                            Text("\(ExternalSources.count(foundNovels.items.count, "novel source")) · \(ExternalSources.count(NovelPluginRepo.languages(foundNovels.items).count, "language"))")
                        }
                    } header: {
                        Text("Found")
                    } footer: {
                        Text("Novel sources are scripts. Each runs in a sandbox and can reach the web only through Reader.")
                    }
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
            .navigationTitle("Add repository")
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
                        } else if let foundNovels {
                            context.insert(ExternalRepoRecord(novelPlugins: foundNovels.url, items: foundNovels.items))
                            try? context.save()
                        }
                        dismiss()
                    } label: { Image(systemName: "checkmark") }
                        .disabled(found == nil && foundNovels == nil)
                        .accessibilityLabel("Add")
                        .accessibilityIdentifier("confirmRepo")
                }
            }
        }
        .onAppear { focused = true }
    }

    private func fetch() async {
        found = nil
        foundNovels = nil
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
        do {
            found = try await ExternalSources.load(url)
        } catch ExternalRepoError.notARepo {
            // Not an extension repository. It may be a novel plugin list, which only Labs > Light novels can use.
            guard let items = try? await NovelPlugins.loadRepo(url) else {
                self.error = ExternalRepoError.notARepo.errorDescription
                return
            }
            if Labs.novelsEnabled() {
                foundNovels = (url, items)
            } else {
                self.error = "That’s a list of novel sources. Turn on Light novels in More › Labs to add it."
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ExternalRepoDetailView: View {
    let repo: ExternalRepoRecord
    @Environment(\.modelContext) private var context
    @AppStorage(ExternalSources.adultKey) private var showAdult = false
    @State private var loaded: ExternalRepo?
    @State private var error: String?
    @State private var language: ExtensionLanguage?
    @State private var query = ""
    @Query private var installed: [InstalledExtensionRecord]
    @State private var working: Set<String> = []
    @State private var failure: String?

    var body: some View {
        List {
            if repo.signingKeyChanged {
                Section {
                    Label(ExternalInstallError.keyChanged.errorDescription ?? "", systemImage: "exclamationmark.shield")
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("keyChanged")
                }
                .listRowBackground(Theme.groupedRow)
            }
            if let loaded {
                let listed = loaded.visible(includeNSFW: showAdult)
                let languages = ExtensionLanguage.present(in: listed)
                // One filter is worth showing only when it hides something.
                if languages.count > 1 || (languages.count == 1 && listed.contains { ExtensionLanguage.of($0.languages) == nil }) {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                chip("All", tag: nil)
                                ForEach(languages, id: \.self) { chip($0.rawValue, tag: $0) }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                    }
                }
                let shown = listed.filter {
                    (language == nil || ExtensionLanguage.of($0.languages) == language) && (query.isEmpty || $0.name.localizedStandardContains(query))
                }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                if shown.isEmpty && !query.isEmpty {
                    ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
                }
                Section {
                    ForEach(shown) { item in
                        HStack(spacing: 12) {
                            SourceIcon(url: item.iconLink(repoIndex: loaded.url), file: ExternalSources.root.appending(path: "\(item.packageName)/icon.png"), name: item.name)
                            VStack(alignment: .leading) {
                                Text(item.name)
                                ExternalSources.detailLine(adult: item.adultTag,
                                                           Text([item.shortLanguage, item.versionName].filter { !$0.isEmpty }.joined(separator: " · "))
                                                               .foregroundStyle(.secondary))
                            }
                            Spacer()
                            trailing(for: item)
                        }
                        .swipeActions {
                            if let record = record(for: item), isOwn(record) {
                                Button("Uninstall", role: .destructive) { ExternalSources.uninstall(record, in: context) }
                            }
                        }
                        .contextMenu {
                            if let record = record(for: item), isOwn(record) {
                                Button("Uninstall", systemImage: "trash", role: .destructive) { ExternalSources.uninstall(record, in: context) }
                            }
                        }
                    }
                }
                .listRowBackground(Theme.groupedRow)
            } else if let error {
                ContentUnavailableView("Couldn’t load", systemImage: "wifi.exclamationmark", description: Text(error))
                    .listRowBackground(Theme.groupedRow)
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .themedList()
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search sources")
        .alert("Couldn’t install", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: {
            Text(failure ?? "")
        }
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
            ExternalSources.pruneMissing(installed, in: context)
            guard let url = URL(string: repo.url) else { return }
            do {
                let fresh = try await ExternalSources.load(url)
                loaded = fresh
                repo.apply(fresh)
                ExternalSources.noteUpdates(from: fresh, in: context)
                try? context.save()
            } catch { self.error = error.localizedDescription }
        }
    }

    /// The installed copy of this package, whichever repository it came from.
    private func record(for item: ExternalSource) -> InstalledExtensionRecord? { installed.first { $0.pkg == item.packageName } }

    private func isOwn(_ record: InstalledExtensionRecord) -> Bool { record.isFrom(repoURL: repo.url, fingerprint: repo.fingerprint) }

    @ViewBuilder
    private func trailing(for item: ExternalSource) -> some View {
        let record = record(for: item)
        if working.contains(item.packageName) {
            ProgressView().accessibilityLabel("Installing")
        } else if let record, !isOwn(record) {
            Text("Installed from another repository").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        } else if let record, !item.isUpdate(over: record.versionCode) {
            Text("Installed · \(record.versionName)").font(.footnote).foregroundStyle(.secondary)
        } else {
            Button(record == nil ? "Install" : "Update") { install(item) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("install-\(item.packageName)")
        }
    }

    private func install(_ item: ExternalSource) {
        working.insert(item.packageName)
        Task {
            defer { working.remove(item.packageName) }
            do { try await ExternalSources.install(item, from: repo, in: context) } catch { failure = error.localizedDescription }
        }
    }

    private var subtitle: String {
        let count = loaded?.sourceCount(includeNSFW: showAdult) ?? repo.sourceCount(showAdult: showAdult)
        let day = repo.lastRefreshedAt.map { Calendar.current.isDateInToday($0) ? "today" : $0.formatted(date: .abbreviated, time: .omitted) }
        return [ExternalSources.count(count, "source"), day.map { "Refreshed \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    private func chip(_ title: String, tag: ExtensionLanguage?) -> some View {
        Button(title) { language = tag }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .foregroundStyle(language == tag ? Theme.label : Theme.secondary)
            .background(language == tag ? Theme.raised : .clear, in: Capsule())
            .buttonStyle(.plain)
    }
}
