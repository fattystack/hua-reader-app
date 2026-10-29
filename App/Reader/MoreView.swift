import ReaderCore
import SwiftUI

struct MoreView: View {
    @Environment(DownloadQueue.self) private var downloads
    @Environment(Trackers.self) private var trackers
    @AppStorage(ReadingMode.defaultPreferenceKey) private var defaultModeRaw = "auto"
    @AppStorage("appearance") private var appearanceRaw = AppearancePreference.system.rawValue
    @AppStorage(Privacy.incognitoKey) private var incognito = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        LibrarySettingsView()
                    } label: {
                        MoreRow(title: "Library")
                    }
                    .accessibilityIdentifier("more-library")
                    NavigationLink {
                        ReaderDefaultsView()
                    } label: {
                        MoreRow(title: "Reader", value: readerValue)
                    }
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        MoreRow(title: "Downloads", value: queuedValue)
                    }
                    NavigationLink {
                        TrackingView()
                    } label: {
                        MoreRow(title: "Tracking", value: trackingValue)
                    }
                } header: {
                    Text("Reading").textCase(nil)
                }
                Section {
                    NavigationLink {
                        BrowseSettingsView()
                    } label: {
                        MoreRow(title: "Browse")
                    }
                    .accessibilityIdentifier("more-browse")
                    NavigationLink {
                        BackupRestoreView()
                    } label: {
                        MoreRow(title: "Backup and restore")
                    }
                    NavigationLink {
                        SecuritySettingsView()
                    } label: {
                        MoreRow(title: "Security", value: incognito ? "Incognito" : "")
                    }
                    NavigationLink {
                        AppearanceSettingsView()
                    } label: {
                        MoreRow(title: "Appearance", value: appearanceValue)
                    }
                    NavigationLink {
                        AboutView()
                    } label: {
                        MoreRow(title: "About")
                    }
                } header: {
                    Text("App").textCase(nil)
                }
                #if DEBUG
                if WebCheckFixture.enabled { WebCheckFixtureRow() }
                #endif
            }
            .navigationTitle("More")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    private var readerValue: String {
        switch ReadingMode(rawValue: defaultModeRaw) {
        case .vertical: "Strip"
        case .ltr, .rtl: "Paged"
        case nil: "Automatic"
        }
    }

    private var queuedValue: String {
        let queued = downloads.state.items.filter {
            switch $0.state {
            case .waiting, .downloading: true
            case .done, .failed: false
            }
        }.count
        guard queued > 0 else { return "" }
        return "\(queued) queued"
    }

    private var trackingValue: String {
        trackers.all.filter(\.isSignedIn).map(\.service.name).joined(separator: ", ")
    }

    private var appearanceValue: String {
        AppearancePreference(rawValue: appearanceRaw)?.title ?? AppearancePreference.system.title
    }
}

/// A More row: sentence-case title, optional value in the secondary color, and the system chevron from the link.
private struct MoreRow: View {
    let title: String
    var value = ""

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer(minLength: 12)
            if !value.isEmpty {
                Text(value)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
