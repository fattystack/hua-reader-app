import ReaderCore
import SwiftData
import SwiftUI

/// More > Advanced: storage, the watched folder, the automatic Library refresh, title languages, and About.
struct AdvancedSettingsView: View {
    @Environment(WatchedFolderController.self) private var watched
    @Environment(ImportController.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @State private var pickingFolder = false
    @AppStorage(LibraryRefresh.autoKey) private var autoRefresh = true

    var body: some View {
        ThemedList {
            Section {
                NavigationLink("Storage") { StorageView() }
            } footer: {
                Text("Reader stores comics on this device and doesn’t upload them.")
            }
            watchedSection
            Section {
                Toggle("Refresh library automatically", isOn: $autoRefresh)
            } footer: {
                Text("While Reader is open, your Library is checked for new chapters when you open the app and every 15 minutes after. Pull down on the Library to check now.")
            }
            Section {
                NavigationLink("Title languages") { TitleLanguagesView() }
            } footer: {
                Text("Which languages the series page shows alternative titles in.")
            }
            Section {
                NavigationLink("About") { AboutView() }
            }
        }
        .navigationTitle("Advanced")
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
                LabeledContent("Watched folder") {
                    Text(name).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Button("Check now") {
                    Task { await watched.check(importer: importer, context: modelContext) }
                }
                .disabled(watched.isChecking || importer.isImporting)
                Button("Stop watching", role: .destructive) { watched.stop() }
            } else {
                Button("Watched folder") { pickingFolder = true }
            }
        } footer: {
            Text(watched.message ?? "Pick a folder in Files or iCloud Drive. New CBZ, ZIP and PDF files in it are imported when you open Reader.")
        }
    }
}

/// More > Privacy & security. The in-app browser cookies; the Incognito switch is on More itself.
struct SecuritySettingsView: View {
    @State private var confirmClearCookies = false
    @State private var cookiesCleared = false

    var body: some View {
        ThemedList {
            Section {
                Button("Clear cookies", role: .destructive) { confirmClearCookies = true }
            } footer: {
                Text(cookiesCleared
                    ? "Cleared. A site may ask you to check again the next time it loads."
                    : "Forgets the checks and sign-ins Extensions saved in the in-app browser.")
            }
        }
        .navigationTitle("Privacy & security")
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
        ThemedList {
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

/// More > Backup & restore: backups and imports, then the iCloud sync switch.
struct BackupRestoreView: View {
    var body: some View {
        ThemedList {
            BackupSection()
            ICloudSyncSection()
        }
        .navigationTitle("Backup & restore")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The iCloud sync switch. Off and greyed out in builds without the iCloud entitlement (READER_ICLOUD, see
/// docs/icloud-sync.md), which is every build from the repo.
private struct ICloudSyncSection: View {
    @AppStorage(CloudSync.enabledKey) private var iCloudSync = false

    var body: some View {
        Section {
            Toggle(CloudSync.isAvailable ? "iCloud sync" : "iCloud sync (Unavailable)", isOn: Binding(
                get: { CloudSync.isAvailable && iCloudSync },
                set: { iCloudSync = $0 }
            ))
            .disabled(!CloudSync.isAvailable)
            .accessibilityIdentifier("icloud-sync")
        } header: {
            Text("iCloud")
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        guard CloudSync.isAvailable else {
            return "iCloud sync isn’t available in this version of Reader. Your library and reading progress stay on this device."
        }
        if iCloudSync, let failure = CloudSync.startFailure {
            return "iCloud couldn’t start, so your library is on this device only for now. \(failure)"
        }
        return "Syncs your library, categories and reading progress across your devices. Comic files stay on each device, and a second device can show duplicates for now. Takes effect the next time you open Reader."
    }
}

/// More > Reader: the reader defaults, plus the switches that only live here.
struct ReaderDefaultsView: View {
    @AppStorage(ReaderDisplaySettings.brightnessKey) private var brightness = 1.0
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage(ChapterAlerts.enabledKey) private var chapterAlerts = false

    var body: some View {
        ReaderSettingsPage {
            NovelDefaultsSection()
            Section {
                HStack {
                    Image(systemName: "sun.min").accessibilityHidden(true)
                    Slider(value: $brightness, in: 0.2...1) { Text("Brightness") }
                    Image(systemName: "sun.max").accessibilityHidden(true)
                }
                Toggle("Page-turn haptics", isOn: $hapticsEnabled)
                Toggle("New-chapter alerts", isOn: Binding(
                    get: { chapterAlerts },
                    set: { on in
                        guard on else { chapterAlerts = false; ChapterAlerts.disable(); return }
                        Task { chapterAlerts = await ChapterAlerts.enable() }
                    }
                ))
            } footer: {
                Text("The reader's brightness slider sets this same value. Mode, scale, background and crop borders picked in the reader are kept for that series.")
            }
        }
    }
}

/// More > Reader: the novel reader's page turn, theme and type, the same settings
/// its Aa sheet edits. They apply to every novel.
private struct NovelDefaultsSection: View {
    @State private var settings = NovelReaderSettings.load(from: .standard)

    var body: some View {
        Section {
            Picker("Page turn", selection: $settings.paged) {
                Text("Pages").tag(true)
                Text("Scroll").tag(false)
            }
            // The presets, then the saved themes, as in the reader's Theme & Colors; picking one replaces custom colors.
            ReaderMenuRow(
                title: "Theme",
                selection: Binding(get: { settings.colors }, set: { settings.choose($0) }),
                options: settings.themeChoices
            ) { settings.themeLabel(for: $0) }
            ColorPicker("Background color", selection: Binding(
                get: { Color(novelHex: settings.colors.background) },
                set: { settings.setBackground("#" + ReaderBackground.hex($0)) }
            ), supportsOpacity: false)
            ColorPicker("Text color", selection: Binding(
                get: { Color(novelHex: settings.colors.text) },
                set: { settings.setText("#" + ReaderBackground.hex($0)) }
            ), supportsOpacity: false)
            ReaderMenuRow(title: "Font", selection: $settings.font, options: NovelFont.allCases) { $0.label }
            Stepper(value: $settings.size, in: NovelReaderSettings.sizeRange) {
                HStack {
                    Text("Text size")
                    Spacer()
                    Text("\(settings.size) pt").monospacedDigit().foregroundStyle(Theme.secondary)
                }
            }
            .accessibilityValue("\(settings.size) points")
            ReaderMenuRow(title: "Spacing", selection: $settings.spacing, options: NovelSpacing.allCases) { $0.label }
        } header: {
            ListHeader("Light novels")
        } footer: {
            Text("Applies to all novels. Aa in the novel reader changes these same settings, and Customize there saves colors as themes of their own. Keep screen on applies to novels too.")
        }
        .onAppear { settings = NovelReaderSettings.load(from: .standard) }
        .onChange(of: settings) { _, updated in updated.save(to: .standard) }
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
        ThemedForm {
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
                                    Text("Device language").font(.caption).foregroundStyle(Theme.secondary)
                                }
                            }
                            Spacer()
                            if selected.contains(code) { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                        }
                        .contentShape(Rectangle())
                    }
                    .foregroundStyle(Theme.label)
                    .accessibilityAddTraits(selected.contains(code) ? .isSelected : [])
                }
            } header: {
                ListHeader("Languages")
            } footer: {
                Text("A series page lists alternative titles in these languages when its description is expanded. “Show all titles” under them lists the rest. Search always matches every title.")
            }
            Section {
                Toggle("Hide original-language title", isOn: $hideOriginal)
            }
        }
        .navigationTitle("Title languages")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct StorageView: View {
    @Query(sort: \ComicRecord.title) private var comics: [ComicRecord]
    @State private var total: Int64?
    @State private var sizes: [UUID: Int64] = [:]
    @State private var cacheCleared = false

    var body: some View {
        ThemedList {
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
    var body: some View {
        ThemedList {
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
    }

    private func info(_ key: String, _ fallback: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? fallback
    }
}

struct CreditsView: View {
    var body: some View {
        ThemedList {
            Section {
                Text(Credits.noCodeStatement)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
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
                            .foregroundStyle(Theme.secondary)
                        ForEach(project.copyright, id: \.self) { line in
                            Text(line).font(.footnote)
                        }
                        Text(project.url)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondary)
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
                            .foregroundStyle(Theme.secondary)
                        Text(dependency.url)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondary)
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
                            .foregroundStyle(Theme.secondary)
                        Text(library.url)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondary)
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(library.name), \(library.license) license")
                }
            }

            Section {
                ForEach(Credits.scriptLibraries, id: \.name) { library in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(library.name)
                                .font(.body.weight(.semibold))
                            Spacer()
                            LicenseBadge(text: library.license)
                        }
                        Text("\(library.version) · \(library.copyright)")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondary)
                        Text(library.url)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondary)
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(library.name), \(library.license) license")
                }
            } header: {
                Text("Novel source runtime")
            } footer: {
                Text("Bundled for novel sources, with the libraries they use.")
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

/// The license name as quiet mono meta next to a project, not a pill.
private struct LicenseBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.monospaced())
            .foregroundStyle(Theme.secondary)
    }
}

struct LicensesView: View {
    var body: some View {
        ThemedList {
            NavigationLink("Apache License 2.0 (Mihon, Komikku)") {
                LicenseTextView(title: "Apache-2.0", resource: "Apache-2.0")
            }
            NavigationLink("MIT License (ZIPFoundation)") {
                LicenseTextView(title: "ZIPFoundation", resource: "ZIPFoundation-LICENSE")
            }
            NavigationLink("Apache License 2.0 (dexvm)") {
                LicenseTextView(title: "dexvm", resource: "dexvm-LICENSE")
            }
            NavigationLink("Novel source runtime libraries") {
                LicenseTextView(title: "Novel source runtime", resource: "novel-runtime-LICENSES")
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
        .themedPage()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var text: String {
        Bundle.main.url(forResource: resource, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "License text unavailable."
    }
}
