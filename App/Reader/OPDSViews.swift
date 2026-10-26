import ReaderCore
import SwiftData
import SwiftUI

struct OPDSLocation: Hashable {
    var source: ServerSource
    var url: URL
    var title: String
}

struct OPDSBook: Hashable {
    var source: ServerSource
    var entry: OPDSEntry
}

struct OPDSFeedView: View {
    let location: OPDSLocation
    @State private var entries: [OPDSEntry] = []
    @State private var next: URL?
    @State private var search: OPDSSearch?
    @State private var query = ""
    @State private var showingSearch = false
    @State private var loading = false
    @State private var generation = 0
    @State private var errorMessage: String?

    var body: some View {
        List {
            ForEach(entries, id: \.self) { entry in
                row(entry)
            }
            if let next {
                Button("Load more") { Task { await load(next, append: true) } }
                    .onAppear { Task { await load(next, append: true) } }
            }
        }
        .overlay {
            if loading && entries.isEmpty {
                ProgressView()
            } else if entries.isEmpty && errorMessage == nil {
                ContentUnavailableView(showingSearch ? "No Results" : "Nothing Here", systemImage: "books.vertical")
            }
        }
        .navigationTitle(location.title)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SearchIf(enabled: search != nil, text: $query))
        .onSubmit(of: .search) { Task { await runSearch() } }
        .onChange(of: query) { _, text in
            guard text.isEmpty, showingSearch else { return }
            showingSearch = false
            Task { await load(location.url, append: false) }
        }
        .task { await load(location.url, append: false) }
        .alert(
            "Couldn't load catalog",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func row(_ entry: OPDSEntry) -> some View {
        if let target = entry.navigation, entry.acquisitions.isEmpty {
            NavigationLink(value: OPDSLocation(source: location.source, url: target, title: entry.title)) {
                Label(entry.title, systemImage: "folder")
            }
        } else {
            NavigationLink(value: OPDSBook(source: location.source, entry: entry)) {
                HStack(spacing: 12) {
                    OPDSThumbnail(url: entry.thumbnail, source: location.source)
                        .frame(width: 44, height: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).lineLimit(2)
                        if let author = entry.author {
                            Text(author).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func load(_ url: URL, append: Bool) async {
        guard !loading || !append else { return }
        if !append { generation += 1 }
        let mine = generation
        loading = true
        defer { if mine == generation { loading = false } }
        do {
            let feed = try await ServerClient.feed(url, source: location.source)
            guard mine == generation else { return }
            entries = append ? entries + feed.entries : feed.entries
            next = feed.next
            if !showingSearch { search = feed.search }
        } catch {
            guard mine == generation else { return }
            if !append { entries = [] }
            next = nil
            errorMessage = error.localizedDescription
        }
    }

    private func runSearch() async {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty, var found = search else { return }
        do {
            if case .description(let url) = found {
                let data = try await ServerClient.data(url, source: location.source)
                guard let template = OPDSParser.openSearchTemplate(data) else { throw OPDSError.notOPDS }
                found = .template(template, base: url)
                search = found
            }
            guard let url = found.url(for: term) else { throw OPDSError.notOPDS }
            showingSearch = true
            await load(url, append: false)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct SearchIf: ViewModifier {
    var enabled: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if enabled {
            content.searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search catalog")
        } else {
            content
        }
    }
}

struct OPDSThumbnail: View {
    let url: URL?
    let source: ServerSource
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        // shortcut: full-size thumbnails, no cache; downsample and cache when the lists get long.
        .task {
            guard let url, let data = try? await ServerClient.data(url, source: source) else { return }
            image = UIImage(data: data)
        }
        .accessibilityHidden(true)
    }
}

struct OPDSBookView: View {
    let book: OPDSBook
    @Environment(ImportController.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @State private var downloading = false
    @State private var added = false
    @State private var errorMessage: String?

    private var acquisition: OPDSAcquisition? {
        book.entry.acquisitions.first { $0.kind == .archive } ?? book.entry.acquisitions.first { $0.kind == .pdf }
            ?? book.entry.acquisitions.first { $0.kind == .image }
    }

    private var unsupportedReason: String {
        for item in book.entry.acquisitions {
            if case .unsupported(let message) = item.kind { return message }
        }
        return "This entry has no download."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    OPDSThumbnail(url: book.entry.thumbnail, source: book.source)
                        .frame(width: 110, height: 160)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(book.entry.title).font(.title3.bold())
                        if let author = book.entry.author {
                            Text(author).foregroundStyle(.secondary)
                        }
                    }
                }
                if let acquisition {
                    Button {
                        Task { await download(acquisition) }
                    } label: {
                        HStack {
                            if downloading { ProgressView() }
                            Text(added ? "Added to Library" : downloading ? "Downloading…" : "Download")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(downloading || added)
                } else {
                    Text("\(unsupportedReason) Reader can't download this entry.")
                        .foregroundStyle(.secondary)
                }
                if let summary = book.entry.summary {
                    Text(summary)
                }
            }
            .padding()
        }
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            "Couldn't download",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func download(_ acquisition: OPDSAcquisition) async {
        downloading = true
        defer { downloading = false }
        let base = book.entry.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let name = (base.isEmpty ? "Download" : base) + "." + acquisition.fileExtension
        do {
            let file = try await ServerClient.download(acquisition.url, source: book.source, name: name)
            // shortcut: the temp file is left for the system to purge; the import may be queued behind another one.
            added = await importer.importFiles([SecurityScope(file)], context: modelContext)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct AddServerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var name = ""
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var kind = ServerKind.opds

    private var url: URL? {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: full), url.host?.isEmpty == false,
              ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $kind) {
                        ForEach(ServerKind.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    TextField("Name", text: $name)
                    TextField(kind == .opds ? "Catalog URL" : "Server URL", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text(kind == .opds
                        ? "An OPDS 1.2 or 2.0 address, for example http://192.168.1.5:8080/opds."
                        : "Your Komga address, for example http://192.168.1.5:25600.")
                }
                Section("Sign in (optional)") {
                    TextField("Username", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                }
            }
            .navigationTitle("Add Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { save() }.disabled(url == nil)
                }
            }
        }
    }

    private func save() {
        guard let url else { return }
        let title = name.trimmingCharacters(in: .whitespaces)
        let user = username.trimmingCharacters(in: .whitespaces)
        let server = ServerRecord(
            name: title.isEmpty ? (url.host ?? "Server") : title,
            urlString: url.absoluteString,
            username: user,
            kind: kind
        )
        modelContext.insert(server)
        try? modelContext.save()
        if !user.isEmpty { Keychain.setPassword(password, for: server.id) }
        dismiss()
    }
}
