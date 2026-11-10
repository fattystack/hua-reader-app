import ReaderCore
import SwiftData
import SwiftUI

@main
struct ReaderApp: App {
    private let container: ModelContainer
    @Environment(\.scenePhase) private var scenePhase
    /// App-level state lives as long as the process, so the logo plays on a cold start and not on a return from the
    /// background.
    @State private var showSplash = LaunchSplash.shouldShow
    #if DEBUG
    @State private var alertsReport = ""
    #endif

    init() {
        UINavigationBar.appearance().layoutMargins.left = Theme.margin
        UINavigationBar.appearance().layoutMargins.right = Theme.margin
        container = Self.makeContainer()
        ChapterAlerts.register(container: container)
        // A series page sorts its alternative titles by language. Loading the recognizer in the background now keeps
        // that cost out of the first series opened.
        Task.detached(priority: .utility) { TitleLanguage.warmUp() }
        #if DEBUG
        UITestSeed.applyIfRequested(to: container)
        OPDSFixture.applyIfRequested(to: container)
        ExternalRepoFixture.applyIfRequested(to: container)
        ChapterAlertsDebug.seedUpdatesIfRequested(container: container)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .overlay {
                    if showSplash { LaunchSplash { showSplash = false } }
                }
                #if DEBUG
                .overlay(alignment: .bottom) {
                    if !alertsReport.isEmpty { Text(alertsReport).font(.caption2).accessibilityIdentifier("chapterAlertsReport") }
                }
                .task {
                    if let report = await ChapterAlertsDebug.runIfRequested(container: container) { alertsReport = report }
                }
                #endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, UserDefaults.standard.bool(forKey: ChapterAlerts.enabledKey) { ChapterAlerts.schedule() }
        }
        .modelContainer(container)
    }

    @MainActor
    private static func makeContainer() -> ModelContainer {
        // A CloudKit store that will not open (a missing entitlement, an unsigned container, a schema CloudKit rejects)
        // falls back to the same store file on this device only, never to an empty in-memory library.
        if CloudSync.isActive {
            do {
                return try openStore(cloud: true)
            } catch {
                CloudSync.startFailure = error.localizedDescription
            }
        }
        do {
            return try openStore(cloud: false)
        } catch {
            do {
                return try ModelContainer(
                    for: ComicRecord.self,
                    CategoryRecord.self,
                    ServerRecord.self,
                    UpdateRecord.self,
                    SavedSeries.self,
                    ExternalRepoRecord.self,
                    InstalledExtensionRecord.self,
                    InstalledNovelPluginRecord.self,
                    configurations: ModelConfiguration(isStoredInMemoryOnly: true)
                )
            } catch {
                preconditionFailure("Unable to open the library store.")
            }
        }
    }

    private static func openStore(cloud: Bool) throws -> ModelContainer {
        // The default configuration name is unchanged, so existing on-device stores keep opening.
        let synced: [any PersistentModel.Type] = [ComicRecord.self, CategoryRecord.self, ServerRecord.self, UpdateRecord.self, SavedSeries.self, ExternalRepoRecord.self]
        let syncedSchema = Schema(synced)
        let localSchema = Schema([InstalledExtensionRecord.self, InstalledNovelPluginRecord.self])
        let cloudKit: ModelConfiguration.CloudKitDatabase = cloud ? .private(CloudSync.containerID) : .none
        let configurations: [ModelConfiguration]
        if let folder = try testStoreFolder() {
            // UI-test seeding deletes the library. In the real store file, a CloudKit mirror would export those deletes
            // at the next launch with sync on, so tests keep their own files. On disk, as tests relaunch the app.
            configurations = [
                ModelConfiguration(schema: syncedSchema, url: folder.appending(path: "default.store"), cloudKitDatabase: .none),
                ModelConfiguration("LocalOnly", schema: localSchema, url: folder.appending(path: "LocalOnly.store"), cloudKitDatabase: .none),
            ]
        } else {
            configurations = [
                ModelConfiguration(schema: syncedSchema, cloudKitDatabase: cloudKit),
                // Installed packages and plugins describe files on this device only, so they never sync.
                ModelConfiguration("LocalOnly", schema: localSchema, cloudKitDatabase: .none),
            ]
        }
        return try ModelContainer(for: Schema(synced + [InstalledExtensionRecord.self, InstalledNovelPluginRecord.self]), configurations: configurations)
    }

    /// Where UI tests and the unit-test host keep their store, apart from the user's; nil for every other launch.
    private static func testStoreFolder() throws -> URL? {
        guard CloudSync.underTest else { return nil }
        let folder = URL.applicationSupportDirectory.appending(path: "TestStore", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
