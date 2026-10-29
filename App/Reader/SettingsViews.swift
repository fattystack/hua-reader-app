import ReaderCore
import SwiftData
import SwiftUI

/// More > Library. Statistics, storage, and the watched folder stay one tap away.
struct LibrarySettingsView: View {
    @Environment(WatchedFolderController.self) private var watched
    @Environment(ImportController.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @State private var pickingFolder = false

    var body: some View {
        List {
            Section {
                NavigationLink("Statistics") { StatisticsView() }
                NavigationLink("Storage") { StorageView() }
            } footer: {
                Text("Reader stores comics on this device and doesn’t upload them.")
            }
            watchedSection
        }
        .navigationTitle("Library")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                watched.watch(url)
                Task { await watched.check(importer: importer, context: modelContext) }
            }
        }
    }

    private var watchedSection: some View {
        Section {
            if let name = watched.folderName {
                LabeledContent("Watched Folder") {
                    Text(name).foregroundStyle(.secondary).lineLimit(1)
                }
                Button("Check Now") {
                    Task { await watched.check(importer: importer, context: modelContext) }
                }
                .disabled(watched.isChecking || importer.isImporting)
                Button("Stop Watching", role: .destructive) { watched.stop() }
            } else {
                Button("Watched Folder") { pickingFolder = true }
            }
        } footer: {
            Text(watched.message ?? "Pick a folder in Files or iCloud Drive. New CBZ, ZIP and PDF files in it are imported when you open Reader.")
        }
    }
}

/// More > Browse. Title languages. Extensions themselves live in Browse's menu.
struct BrowseSettingsView: View {
    var body: some View {
        List {
            Section {
                NavigationLink("Title Languages") { TitleLanguagesView() }
            }
        }
        .navigationTitle("Browse")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// More > Security. Incognito and the in-app browser cookies.
struct SecuritySettingsView: View {
    @AppStorage(Privacy.incognitoKey) private var incognito = false
    @AppStorage(Privacy.downloadedOnlyKey) private var downloadedOnly = false
    @State private var confirmClearCookies = false
    @State private var cookiesCleared = false

    var body: some View {
        List {
            Section {
                Toggle("Incognito mode", isOn: $incognito)
            } footer: {
                Text("Pauses reading history and progress.")
            }
            Section {
                Toggle("Downloaded only", isOn: $downloadedOnly)
            } footer: {
                Text("Hides servers and skips update checks.")
            }
            Section {
                Button("Clear cookies", role: .destructive) { confirmClearCookies = true }
            } footer: {
                Text(cookiesCleared
                    ? "Cleared. A site may ask you to check again the next time it loads."
                    : "Forgets the checks and sign-ins Extensions saved in the in-app browser.")
            }
        }
        .navigationTitle("Security")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Clear cookies?", isPresented: $confirmClearCookies, titleVisibility: .visible) {
            Button("Clear cookies", role: .destructive) {
                WebCheck.clearCookies()
                cookiesCleared = true
            }
        } message: {
            Text("Extensions will forget site checks and sign-ins from the in-app browser.")
        }
    }
}

/// More > Appearance. Light, Dark, or System.
struct AppearanceSettingsView: View {
    @AppStorage("appearance") private var appearanceRaw = AppearancePreference.system.rawValue

    var body: some View {
        List {
            Section {
                Picker("Appearance", selection: $appearanceRaw) {
                    ForEach(AppearancePreference.allCases) { preference in
                        Text(preference.title).tag(preference.rawValue)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } footer: {
                Text("System follows your device setting.")
            }
        }
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// More > Backup and restore, plus iCloud when the build has it.
struct BackupRestoreView: View {
    @Environment(ProStore.self) private var pro
    @AppStorage(CloudSync.enabledKey) private var iCloudSync = false
    @State private var showPaywall = false

    var body: some View {
        List {
            BackupSection()
            if CloudSync.isAvailable {
                Section {
                    Toggle("iCloud Sync (Pro)", isOn: Binding(
                        get: { iCloudSync },
                        set: { on in
                            if on && !pro.isPro { showPaywall = true } else { iCloudSync = on }
                        }
                    ))
                } footer: {
                    Text("Syncs your library, categories and reading progress across your devices. Comic files stay on each device. Takes effect the next time you open Reader.")
                }
            }
        }
        .navigationTitle("Backup and restore")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }
}

/// App-wide reader defaults. The open comic or series keeps its own values from the reader sheet.
struct ReaderDefaultsView: View {
    private static let automatic = "auto"

    @AppStorage(ReadingMode.defaultPreferenceKey) private var defaultModeRaw = Self.automatic
    @AppStorage(ReaderDisplaySettings.backgroundKey) private var backgroundRaw = ReaderBackground.black.rawValue
    @AppStorage(ReaderDisplaySettings.brightnessKey) private var brightness = 1.0
    @AppStorage(ReaderDisplaySettings.keepAwakeKey) private var keepAwake = true
    @AppStorage(ReaderDisplaySettings.spreadsKey) private var spreads = true
    @AppStorage(NightLight.enabledKey) private var nightLight = false
    @AppStorage(NightLight.warmthKey) private var warmth = NightLight.defaultWarmth
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @Environment(ProStore.self) private var pro
    @State private var showPaywall = false
    @AppStorage(ChapterAlerts.enabledKey) private var chapterAlerts = false

    var body: some View {
        ReaderSettingsControls(
            mode: Binding(
                get: { ReadingMode(rawValue: defaultModeRaw) },
                set: { defaultModeRaw = $0?.rawValue ?? Self.automatic }
            ),
            showsAutomatic: true,
            modeFooter: "Automatic follows the pages: right to left, or strip when most pages are tall. A choice in the reader is kept for that comic or series. Strip is the webtoon layout.",
            backgroundRaw: $backgroundRaw,
            keepAwake: $keepAwake,
            spreads: $spreads,
            brightness: $brightness,
            nightLight: $nightLight,
            warmth: $warmth,
            sectionFooter: "Defaults. The reader settings change the comic or series you have open.",
            hapticsEnabled: $hapticsEnabled,
            chapterAlerts: Binding(
                get: { chapterAlerts },
                set: { on in
                    guard on else { chapterAlerts = false; ChapterAlerts.disable(); return }
                    guard pro.isPro else { showPaywall = true; return }
                    Task { chapterAlerts = await ChapterAlerts.enable() }
                }
            )
        )
        .navigationTitle("Reader")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }
}

/// Which languages the series page shows alternative titles in.
struct TitleLanguagesView: View {
    @AppStorage(TitleLanguages.languagesKey) private var stored = ""
    @AppStorage(TitleLanguages.hideOriginalKey) private var hideOriginal = false

    private static let device = Locale.current.language.languageCode?.identifier ?? "en"
    private static let languages = [device] + ["en", "ja", "ko", "zh", "es", "pt", "fr", "de", "it", "ru", "id", "vi", "th", "ar"]
        .filter { $0 != device }

    // shortcut: unchecking the last language falls back to the defaults, so at least one is always on.
    private var selected: Set<String> { TitlePreferences(stored: stored).languages }

    var body: some View {
        Form {
            Section {
                ForEach(Self.languages, id: \.self) { code in
                    Button {
                        var next = selected
                        if !next.insert(code).inserted { next.remove(code) }
                        stored = Self.languages.filter(next.contains).joined(separator: ",")
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(TitleLanguages.name(code))
                                if code == Self.device {
                                    Text("Device language").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if selected.contains(code) { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }
                        .contentShape(Rectangle())
                    }
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(selected.contains(code) ? .isSelected : [])
                }
            } header: {
                Text("Alternative titles are shown in these languages.").textCase(nil)
            } footer: {
                Text("Titles in other languages stay behind Show All. Search always matches every title.")
            }
            Section {
                Toggle("Hide original-language title", isOn: $hideOriginal)
            }
        }
        .navigationTitle("Title Languages")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct StorageView: View {
    @Query(sort: \ComicRecord.title) private var comics: [ComicRecord]
    @State private var total: Int64?
    @State private var sizes: [UUID: Int64] = [:]
    @State private var cacheCleared = false

    var body: some View {
        List {
            Section {
                LabeledContent("Library", value: total.map(Self.format) ?? "Calculating…")
            } footer: {
                Text("Space used by the comics you imported. Delete comics from the library.")
            }

            if !comics.isEmpty {
                Section("Comics") {
                    ForEach(comics.sorted { (sizes[$0.id] ?? 0) > (sizes[$1.id] ?? 0) }) { comic in
                        LabeledContent {
                            Text(sizes[comic.id].map(Self.format) ?? "…")
                        } label: {
                            Text(comic.title).lineLimit(2)
                        }
                    }
                }
            }

            Section {
                Button("Clear image cache") {
                    PageImageCache.shared.removeAll()
                    cacheCleared = true
                }
                .disabled(cacheCleared)
            } footer: {
                Text(cacheCleared
                    ? "Cleared. Pages decode again the next time you read."
                    : "Frees decoded pages held in memory. Covers are saved with each comic and aren’t affected.")
            }
        }
        .navigationTitle("Storage")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: comics.map(\.id)) {
            let ids = comics.map(\.id)
            let result = await Task.detached {
                (
                    DiskUsage.bytes(at: LibraryFiles.root()),
                    Dictionary(uniqueKeysWithValues: ids.map { ($0, DiskUsage.bytes(at: LibraryFiles.directory(id: $0))) })
                )
            }.value
            total = result.0
            sizes = result.1
        }
    }

    private static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

struct AboutView: View {
    @Environment(ProStore.self) private var pro
    @State private var showPaywall = false

    var body: some View {
        List {
            Section {
                Button {
                    showPaywall = true
                } label: {
                    LabeledContent("Reader Pro", value: pro.isPro ? "Active" : "Free")
                }
                .foregroundStyle(.primary)
            }
            Section {
                LabeledContent("Version", value: info("CFBundleShortVersionString", "1.0"))
                LabeledContent("Build", value: info("CFBundleVersion", "1"))
            }
            Section {
                Text("Reader is a comic and manga reader for iPhone and iPad. It ships empty. You import CBZ, ZIP, and images you already have from Files or iCloud Drive.")
                Text("There is no catalogue, no scrapers, and no plugin system.")
            }
            Section("Privacy") {
                Text("Reader only contacts catalog servers you add yourself, and has no ads or analytics. Your comics and reading progress stay on this device.")
            }
            Section {
                NavigationLink("Credits") { CreditsView() }
                NavigationLink("Licenses") { LicensesView() }
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }

    private func info(_ key: String, _ fallback: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? fallback
    }
}

struct CreditsView: View {
    var body: some View {
        List {
            Section {
                Text(Credits.noCodeStatement)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(Credits.inspirations, id: \.name) { project in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(project.name)
                                .font(.body.weight(.semibold))
                            Spacer()
                            LicenseBadge(text: project.license)
                        }
                        Text(project.note)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        ForEach(project.copyright, id: \.self) { line in
                            Text(line).font(.footnote)
                        }
                        Text(project.url)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(project.name), \(project.license). \(project.note) \(project.copyright.joined(separator: ". "))")
                }
            } header: {
                Text("Inspired by")
            } footer: {
                Text(Credits.apacheNotice)
            }

            Section("Swift packages") {
                ForEach(Credits.dependencies, id: \.name) { dependency in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(dependency.name)
                                .font(.body.weight(.semibold))
                            Spacer()
                            LicenseBadge(text: dependency.license)
                        }
                        Text("\(dependency.version) · \(dependency.copyright)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(dependency.url)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(dependency.name), \(dependency.license) license")
                }
            }

            Section("Native libraries") {
                ForEach(Credits.nativeLibraries, id: \.name) { library in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(library.name)
                                .font(.body.weight(.semibold))
                            Spacer()
                            LicenseBadge(text: library.license)
                        }
                        Text("\(library.version) · \(library.copyright)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(library.url)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(library.name), \(library.license) license")
                }
            }

            Section {
                NavigationLink("Full license texts") { LicensesView() }
            } footer: {
                Text("Reader does not contact these sites.")
            }
        }
        .navigationTitle("Credits")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LicenseBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.quaternary, in: Capsule())
    }
}

struct LicensesView: View {
    var body: some View {
        List {
            NavigationLink("Apache License 2.0 (Mihon, Komikku)") {
                LicenseTextView(title: "Apache-2.0", resource: "Apache-2.0")
            }
            NavigationLink("MIT License (ZIPFoundation)") {
                LicenseTextView(title: "ZIPFoundation", resource: "ZIPFoundation-LICENSE")
            }
            NavigationLink("Apache License 2.0 (dexvm)") {
                LicenseTextView(title: "dexvm", resource: "dexvm-LICENSE")
            }
        }
        .navigationTitle("Licenses")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LicenseTextView: View {
    let title: String
    let resource: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var text: String {
        Bundle.main.url(forResource: resource, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "License text unavailable."
    }
}
