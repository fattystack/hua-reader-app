import ReaderCore
import SwiftUI

struct MoreView: View {
    @Environment(DownloadQueue.self) private var downloads
    @Environment(Trackers.self) private var trackers
    @AppStorage(ReadingMode.defaultPreferenceKey) private var defaultModeRaw = "auto"
    @AppStorage("appearance") private var appearanceRaw = AppearancePreference.system.rawValue
    @AppStorage(Privacy.incognitoKey) private var incognito = false
    @AppStorage(Labs.novelsKey) private var novels = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        LibrarySettingsView()
                    } label: {
                        MoreRow(title: "Library")
                    }
                    .moreRowInsets()
                    .accessibilityIdentifier("more-library")
                    NavigationLink {
                        ReaderDefaultsView()
                    } label: {
                        MoreRow(title: "Reader", value: readerValue)
                    }
                    .moreRowInsets()
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        MoreRow(title: "Downloads", value: queuedValue)
                    }
                    .moreRowInsets()
                    NavigationLink {
                        TrackingView()
                    } label: {
                        MoreRow(title: "Tracking", value: trackingValue)
                    }
                    .moreRowInsets()
                } header: {
                    ListHeader("Reading")
                }
                Section {
                    NavigationLink {
                        BrowseSettingsView()
                    } label: {
                        MoreRow(title: "Browse")
                    }
                    .moreRowInsets()
                    .accessibilityIdentifier("more-browse")
                    NavigationLink {
                        BackupRestoreView()
                    } label: {
                        MoreRow(title: "Backup and restore")
                    }
                    .moreRowInsets()
                    NavigationLink {
                        SecuritySettingsView()
                    } label: {
                        MoreRow(title: "Security", value: incognito ? "Incognito" : "")
                    }
                    .moreRowInsets()
                    NavigationLink {
                        AppearanceSettingsView()
                    } label: {
                        MoreRow(title: "Appearance", value: appearanceValue)
                    }
                    .moreRowInsets()
                    NavigationLink {
                        LabsView()
                    } label: {
                        MoreRow(title: "Labs", value: novels ? "Novels" : "")
                    }
                    .moreRowInsets()
                    .accessibilityIdentifier("more-labs")
                    NavigationLink {
                        AboutView()
                    } label: {
                        MoreRow(title: "About")
                    }
                    .moreRowInsets()
                } header: {
                    ListHeader("App")
                }
                #if DEBUG
                if WebCheckFixture.enabled { WebCheckFixtureRow() }
                #endif
            }
            .environment(\.defaultMinListRowHeight, Theme.rowHeight)
            .contentMargins(.horizontal, Theme.margin, for: .scrollContent)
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

private extension View {
    /// v3 rows: 8pt above and below so `Theme.rowHeight` sets the height; rows still grow with Dynamic Type.
    @ViewBuilder func moreRowInsets() -> some View {
        if #available(iOS 26, *) {
            listRowInsets(.vertical, 8) // keeps the system side insets, which the glass group corner follows
        } else {
            listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        }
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
        .font(.callout)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
