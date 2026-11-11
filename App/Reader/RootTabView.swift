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
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var tab = RootTab.library
    @State private var safeBottom: CGFloat = 0
    /// Times each tab was tapped again while selected. Its page pops to its root on each one.
    @State private var reselections: [RootTab: Int] = [:]
    /// `LibraryRefresh.keepFresh` while the app is in the foreground.
    @State private var autoRefresh: Task<Void, Never>?
    /// False once the app has gone to the background: a folder check still running then must not start the refresh.
    @State private var inForeground = true

    /// Liquid Glass gets the floating bar from the system, and iPad keeps the sidebar.
    private var floatingBar: Bool { !Theme.usesGlass && sizeClass == .compact }

    private func page(_ tab: RootTab, @ViewBuilder content: () -> some View) -> some View {
        // Not `.id`: a new identity swaps the tab's NavigationStack for a new one while its bar is on screen, and
        // UIKit asserts in -[UINavigationBar layoutSubviews] (iOS 18, where the floating bar is used).
        content()
            .environment(\.tabReselections, reselections[tab, default: 0])
            .background(TabBarClearance(bottom: floatingBar ? FloatingTabBar.clearance(safeBottom: safeBottom) : 0))
            .toolbar(floatingBar ? .hidden : .automatic, for: .tabBar)
            .tabItem { Label(tab.rawValue, systemImage: tab.symbol) }
            .tag(tab)
    }

    var body: some View {
        TabView(selection: $tab) {
            page(.library) { LibraryView() }
            page(.browse) { BrowseView() }
            page(.more) { MoreView() }
        }
        .tint(Theme.accent)
        .modifier(SidebarTabStyle())
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { safeBottom = $0 }
        .overlay {
            if floatingBar {
                FloatingTabBar(selection: $tab) { reselections[$0, default: 0] += 1 }
                    .padding(.horizontal, Theme.margin)
                    .padding(.bottom, FloatingTabBar.bottomGap)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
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
            .tint(Theme.accent)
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
            startAutoRefresh()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                inForeground = true
                Task {
                    await watched.check(importer: importer, context: modelContext)
                    startAutoRefresh()
                }
            }
            if phase == .background {
                inForeground = false
                autoRefresh?.cancel()
                autoRefresh = nil
            }
        }
        .onOpenURL { url in
            let token = SecurityScope(url)
            Task { await importer.importOpenedFile(token, context: modelContext) }
        }
        .overlay {
            if importer.showsProgress {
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

    /// The Library refreshes by itself while the app is open: now, if the last refresh is old enough, and again every
    /// so often until the app goes to the background. Started once the watched folder has been checked.
    private func startAutoRefresh() {
        guard inForeground, autoRefresh == nil else { return }
        let container = modelContext.container
        autoRefresh = Task { await LibraryRefresh.keepFresh(container: container) }
    }
}

extension EnvironmentValues {
    /// Goes up each time the floating bar's selected tab is tapped again. A tab's root view pops its NavigationStack to
    /// the root when it changes, as the system bar does.
    @Entry var tabReselections = 0
}

private enum RootTab: String, CaseIterable {
    case library = "Library", browse = "Browse", more = "More"

    var symbol: String {
        switch self {
        case .library: "books.vertical"
        case .browse: "safari"
        case .more: "ellipsis"
        }
    }
}

private struct FloatingTabBar: View {
    @Binding var selection: RootTab
    /// Tapping the selected tab returns it to its root, as the system bar does.
    let reselect: (RootTab) -> Void

    static let height: CGFloat = 64
    /// Measured from the screen edge, not the safe area.
    static let bottomGap: CGFloat = 34

    /// Bottom safe area to add so scrolling content can end above the bar.
    static func clearance(safeBottom: CGFloat) -> CGFloat {
        height + 8 + max(bottomGap - safeBottom, 0)
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(RootTab.allCases, id: \.self, content: item)
        }
        .padding(.horizontal, 6)
        .frame(height: Self.height)
        .background(Theme.tabBarFill, in: Capsule())
        .background(.ultraThinMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(Theme.tabBarBorder) }
        .shadow(color: Theme.tabBarShadow, radius: 15, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }

    private func item(_ tab: RootTab) -> some View {
        let selected = tab == selection
        return Button {
            if selected { reselect(tab) } else { selection = tab }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tab.symbol).font(.system(size: 24)).frame(height: 24)
                Text(tab.rawValue).font(.system(size: 10, weight: selected ? .semibold : .medium)).lineLimit(1)
            }
            .foregroundStyle(selected ? Theme.accent : Theme.tabBarItem)
            .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52)
            .background(selected ? Theme.tabBarPill : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tab-\(tab.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        // Fixed-size labels like the system bar: long-press shows them large instead of scaling the pill.
        .accessibilityShowsLargeContentViewer()
    }
}

/// Reserves the floating bar's space on every page. SwiftUI insets stop at a NavigationStack, so pushed pages need the UIKit one.
/// A view, not a child controller: one inside a tab stops the system bar popping to root on reselect.
private struct TabBarClearance: UIViewRepresentable {
    let bottom: CGFloat

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ view: UIView, context: Context) {
        // Deferred: on the first update the view is not in the window yet.
        DispatchQueue.main.async {
            let controller = sequence(first: view as UIResponder, next: \.next).lazy.compactMap { $0 as? UITabBarController }.first
            controller?.additionalSafeAreaInsets.bottom = bottom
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
