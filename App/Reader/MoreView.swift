import ReaderCore
import SwiftData
import SwiftUI

/// More v4: the two privacy switches, then Library and Settings as inset groups with monochrome icon tiles.
struct MoreView: View {
    @Environment(DownloadQueue.self) private var downloads
    @Environment(Trackers.self) private var trackers
    @Query private var categories: [CategoryRecord]
    @AppStorage("appearance") private var appearanceRaw = AppearancePreference.system.rawValue
    @AppStorage(Privacy.incognitoKey) private var incognito = false
    @AppStorage(Privacy.downloadedOnlyKey) private var downloadedOnly = false
    @AppStorage(CloudSync.enabledKey) private var iCloudSync = false
    @AppStorage(Labs.novelsKey) private var novels = false

    private let library: [MoreDestination] = [.downloads, .categories, .statistics, .backup]
    private let settings: [MoreDestination] = [.appearance, .reader, .tracking, .privacy, .advanced, .labs]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    // 20 under the bar, as Library's first card.
                    toggles
                        .padding(.top, 20)
                    MoreGroup("Library", rows: library, value: value)
                    MoreGroup("Settings", rows: settings, value: value)
                    #if DEBUG
                    if WebCheckFixture.enabled { WebCheckFixtureRow().padding(.top, Theme.sectionGap) }
                    #endif
                }
                .padding(.horizontal, Theme.margin)
                .padding(.bottom, 24)
            }
            .themedPage()
            .tabTitle("More")
        }
    }

    /// Downloaded only and Incognito. Every other screen reads them through `Privacy`.
    private var toggles: some View {
        VStack(spacing: 0) {
            Toggle(isOn: $downloadedOnly) {
                Text("Downloaded only").font(Theme.row)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: Self.toggleRowHeight)
            MoreHairline().padding(.leading, 14)
            Toggle(isOn: $incognito) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Incognito").font(Theme.row)
                    Text("Pauses history and tracking")
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: Self.toggleRowHeight)
            .accessibilityLabel("Incognito")
            .accessibilityHint("Pauses history and tracking")
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous))
    }

    /// Switch rows are a little taller than link rows.
    private static let toggleRowHeight: CGFloat = 56

    private func value(for destination: MoreDestination) -> String {
        switch destination {
        case .downloads: count(queued)
        case .categories: count(categories.count)
        case .appearance: AppearancePreference(rawValue: appearanceRaw)?.title ?? AppearancePreference.system.title
        case .tracking: count(trackers.all.filter(\.isSignedIn).count)
        case .labs: [novels ? "Novels" : nil, CloudSync.isAvailable && iCloudSync ? "iCloud" : nil].compactMap { $0 }.joined(separator: ", ")
        case .statistics, .reader, .privacy, .advanced, .backup: ""
        }
    }

    private var queued: Int {
        downloads.state.items.filter {
            switch $0.state {
            case .waiting, .downloading: true
            case .done, .failed: false
            }
        }.count
    }

    /// A live count; nothing is shown for zero.
    private func count(_ value: Int) -> String {
        value > 0 ? "\(value)" : ""
    }
}

/// Every row on More, with the page it pushes. The destinations are the ones UX 14 linked to.
private enum MoreDestination: Hashable {
    case downloads, categories, statistics, backup
    case appearance, reader, tracking, privacy, advanced
    /// Experimental features behind switches; see `LabsView`.
    case labs

    var title: String {
        switch self {
        case .downloads: "Download queue"
        case .categories: "Categories"
        case .statistics: "Statistics"
        case .backup: "Backup & restore"
        case .appearance: "Appearance"
        case .reader: "Reader"
        case .tracking: "Tracking"
        case .privacy: "Privacy & security"
        case .advanced: "Advanced"
        case .labs: "Labs"
        }
    }

    var symbol: String {
        switch self {
        case .downloads: "arrow.down.to.line"
        case .categories: "tag"
        case .statistics: "chart.bar"
        case .backup: "icloud.and.arrow.up"
        case .appearance: "circle.lefthalf.filled"
        case .reader: "book"
        case .tracking: "link"
        case .privacy: "lock"
        case .advanced: "wrench"
        case .labs: "flask"
        }
    }

    @ViewBuilder var page: some View {
        switch self {
        case .downloads: DownloadsView()
        case .categories: CategoryManagerPage()
        case .statistics: StatisticsView()
        case .backup: BackupRestoreView()
        case .appearance: AppearanceSettingsView()
        case .reader: ReaderDefaultsView()
        case .tracking: TrackingView()
        case .privacy: SecuritySettingsView()
        case .advanced: AdvancedSettingsView()
        case .labs: LabsView()
        }
    }
}

/// A sentence-case label over an inset group of rows, with a hairline between rows that starts past the tile.
private struct MoreGroup: View {
    let title: String
    let rows: [MoreDestination]
    let value: (MoreDestination) -> String

    init(_ title: String, rows: [MoreDestination], value: @escaping (MoreDestination) -> String) {
        self.title = title
        self.rows = rows
        self.value = value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GroupHeader(title)
                .padding(.leading, 14) // 34pt from the screen edge with the 20pt margin
                .padding(.bottom, 8)
            VStack(spacing: 0) {
                ForEach(rows, id: \.self) { row in
                    MoreRow(destination: row, value: value(row))
                    if row != rows.last {
                        MoreHairline().padding(.leading, 14 + Theme.tileSize + 12)
                    }
                }
            }
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous))
        }
        .padding(.top, Theme.sectionGap)
    }
}

/// A More row: monochrome icon tile, title, optional value in the secondary color, and a chevron.
private struct MoreRow: View {
    let destination: MoreDestination
    let value: String

    var body: some View {
        NavigationLink {
            destination.page
        } label: {
            HStack(spacing: 12) {
                Image(systemName: destination.symbol)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Theme.label)
                    .frame(width: Theme.tileSize, height: Theme.tileSize)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
                Text(destination.title)
                    .font(Theme.row)
                    .foregroundStyle(Theme.label)
                Spacer(minLength: 8)
                if !value.isEmpty {
                    Text(value)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.chevron)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: Theme.rowHeight)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(destination.title)
            .accessibilityValue(value)
        }
        .buttonStyle(MoreRowStyle())
    }
}

/// Fills the row while it is pressed, the way a list cell highlights.
private struct MoreRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Theme.raised : .clear)
    }
}

/// One-pixel separator in the separator color. Inset it with padding.
private struct MoreHairline: View {
    @Environment(\.displayScale) private var scale

    var body: some View {
        Theme.separator
            .frame(height: 1 / scale)
            .frame(maxWidth: .infinity)
    }
}
