import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct RootTabView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("appearance") private var appearanceRaw = AppearancePreference.system.rawValue
    @AppStorage("hasSeenOnboarding") private var hasSeenOnboarding = false
    @State private var importAfterOnboarding = false
    @State private var importer = ImportController()
    @State private var downloads = DownloadQueue()
    @State private var watched = WatchedFolderController()
    @State private var tracking = Trackers()
    @Query private var installedSources: [InstalledExtensionRecord]
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            LibraryView()
                .tabItem { Label("Library", systemImage: "books.vertical") }
            UpdatesView()
                .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
            HistoryView()
                .tabItem { Label("History", systemImage: "clock") }
            BrowseView()
                .tabItem { Label("Browse", systemImage: "square.grid.2x2") }
            MoreView()
                .badge(installedSources.filter(\.hasUpdate).count)
                .tabItem { Label("More", systemImage: "ellipsis.circle") }
        }
        .tint(Theme.indigo)
        .modifier(SidebarTabStyle())
        .preferredColorScheme(AppearancePreference(rawValue: appearanceRaw)?.colorScheme)
        .environment(importer)
        .environment(downloads)
        .environment(tracking)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { downloads.enteredBackground() }
            if phase == .active {
                downloads.enteredForeground()
                Task { await tracking.retryPending() }
                Task { await ExternalSources.checkForUpdates(in: modelContext) }
            }
        }
        .environment(watched)
        .fullScreenCover(
            isPresented: Binding(get: { !hasSeenOnboarding }, set: { _ in }),
            onDismiss: {
                if importAfterOnboarding { importer.requestPicker() }
            }
        ) {
            OnboardingView { importNow in
                importAfterOnboarding = importNow
                hasSeenOnboarding = true
            }
            .tint(Theme.indigo)
        }
        .fileImporter(
            isPresented: Binding(
                get: { importer.showPicker },
                set: { importer.showPicker = $0 }
            ),
            allowedContentTypes: [.item, .folder],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .failure(let error):
                importer.alertTitle = "Couldn't import"
                importer.alertMessage = error.localizedDescription
            case .success(let urls):
                let tokens = urls.map(SecurityScope.init)
                Task { await importer.importFiles(tokens, context: modelContext) }
            }
        }
        .task {
            #if DEBUG
            let urls = UITestSeed.importFixtures()
            if !urls.isEmpty { await importer.importFiles(urls.map(SecurityScope.init), context: modelContext) }
            if let folder = UITestSeed.watchedFolderFixture() { watched.watch(folder) }
            #endif
            await watched.check(importer: importer, context: modelContext)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await watched.check(importer: importer, context: modelContext) } }
        }
        .onOpenURL { url in
            let token = SecurityScope(url)
            Task { await importer.importOpenedFile(token, context: modelContext) }
        }
        .overlay {
            if importer.isImporting {
                ImportProgressOverlay(controller: importer)
            }
        }
        .alert(
            importer.alertTitle,
            isPresented: Binding(
                get: { importer.alertMessage != nil },
                set: { if !$0 { importer.alertMessage = nil } }
            )
        ) {
            Button("OK") { importer.alertMessage = nil }
        } message: {
            Text(importer.alertMessage ?? "")
        }
    }
}

private struct SidebarTabStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.tabViewStyle(.sidebarAdaptable)
        } else {
            content
        }
    }
}
