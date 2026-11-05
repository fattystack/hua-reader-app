import ReaderCore
import SwiftUI

/// What the pill under the bar says about the Library refresh.
enum LibraryRefreshStatus: Equatable {
    /// A pull let go, before the refresh has counted its series (the watched folder is checked first), and while the
    /// Updates check asks the servers for new chapters.
    case checking
    /// Series being asked, by a pull or the automatic refresh.
    case updating(LibraryRefreshCount)
    /// `opensUpdates`: the check found new chapters, so the pill is a button to Updates.
    case done(String, opensUpdates: Bool)
}

/// The Library's pull to refresh, drawn by the app rather than the system spinner. The system one held the grid
/// pushed down under a spinner for as long as every server took to answer, and the grid shifted under it as chapter
/// counts and imports landed. Here a ring fills with the pull and arms at `LibraryRefreshPolicy.pullThreshold`, with a
/// tick; letting go starts the refresh and the grid springs straight back. A pill under the bar counts the series as
/// they are asked ("Updating 4 of 12 series"), for the automatic refresh too, then says what a pull found and goes.
/// New chapters make the pill a button to Updates.
struct LibraryPullRefresh: ViewModifier {
    /// The refresh; returns the new chapters found, as `LibraryRefresh.run` does.
    var refresh: @MainActor () async -> Int?
    /// Opens Updates, from the pill once new chapters were found.
    var showUpdates: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true

    /// Points pulled past the top; 0 everywhere else, so ordinary scrolling doesn't update anything.
    @State private var pull: CGFloat = 0
    /// A finger is on the list. Only a drag arms the pull; a fling bouncing off the top doesn't.
    @State private var dragging = false
    @State private var armed = false
    /// A pull's refresh is running.
    @State private var waiting = false
    /// What the last pull found, shown for a moment after it.
    @State private var result: LibraryRefreshStatus?
    /// Bumped by each refresh, so an earlier one's timer doesn't take down a later one's pill.
    @State private var runs = 0
    /// Bumped when a refresh finishes, for the haptic.
    @State private var finished = 0

    func body(content: Content) -> some View {
        content
            // A short Library still pulls.
            .scrollBounceBehavior(.always, axes: .vertical)
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                max(0, -(geo.contentOffset.y + geo.contentInsets.top)).rounded()
            } action: { _, distance in
                pull = distance
                guard dragging, !waiting else { return }
                let reached = LibraryRefreshPolicy.pullProgress(Double(distance)) >= 1
                if reached != armed { armed = reached }
            }
            .onScrollPhaseChange { old, new in
                if new == .interacting {
                    dragging = true
                    return
                }
                guard old == .interacting else { return }
                dragging = false
                if armed { start() }
                armed = false
            }
            .overlay(alignment: .top) { ring }
            .overlay(alignment: .top) { pill }
            .sensoryFeedback(.impact(weight: .light), trigger: armed) { old, new in hapticsEnabled && !old && new }
            .sensoryFeedback(.success, trigger: finished) { _, _ in hapticsEnabled }
            // VoiceOver can't pull; the list offers the refresh as an action instead.
            .accessibilityAction(named: Text("Refresh library")) { start() }
    }

    private var pillAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.35, bounce: 0.2)
    }

    /// The series count while any Library refresh runs; otherwise a pull's own state.
    private var shown: LibraryRefreshStatus? {
        let progress = LibraryRefreshProgress.shared
        if progress.isRunning, progress.count.total > 0 {
            return progress.checkingUpdates ? .checking : .updating(progress.count)
        }
        if waiting { return .checking }
        return result
    }

    private func start() {
        guard !waiting else { return }
        runs += 1
        let run = runs
        waiting = true
        result = nil
        Task { @MainActor in
            let found = await refresh()
            let line = LibraryRefreshPolicy.doneLine(newChapters: found, offline: Privacy.offlineOnly)
            let hasNew = (found ?? 0) > 0
            waiting = false
            result = .done(line, opensUpdates: hasNew)
            finished += 1
            AccessibilityNotification.Announcement(line).post()
            // Long enough to tap through to Updates when there is something there.
            try? await Task.sleep(for: .seconds(hasNew ? 5 : 2))
            guard runs == run else { return }
            result = nil
        }
    }

    // MARK: Ring

    /// In the gap the pull opens above the list, centred in it. Grey while pulling; the accent, with the arrow turned
    /// up, once letting go refreshes.
    private var ring: some View {
        let progress = LibraryRefreshPolicy.pullProgress(Double(pull))
        let tint = armed ? Theme.accent : Theme.secondary
        let visible = dragging && !waiting && pull > 0
        return VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Theme.raised, lineWidth: 3)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(nil, value: progress)
                Image(systemName: "arrow.down")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(tint)
                    .rotationEffect(.degrees(armed && !reduceMotion ? 180 : 0))
            }
            .frame(width: 28, height: 28)
            .scaleEffect(armed && !reduceMotion ? 1.08 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.35), value: armed)
            // Both lines take the wider one's width, so the ring doesn't shift sideways as the line swaps.
            ZStack {
                Text("Pull to refresh").opacity(armed ? 0 : 1)
                Text("Release to refresh").opacity(armed ? 1 : 0)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(Theme.secondary)
        }
        .opacity(visible ? min(1, progress * 1.5) : 0)
        .animation(.easeOut(duration: 0.15), value: visible)
        .offset(y: pull / 2 - 26)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Pill

    private var pill: some View {
        let status = shown
        return ZStack {
            if let status {
                LibraryRefreshPill(status: status, open: {
                    result = nil
                    showUpdates()
                })
                .padding(.top, 8)
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(pillAnimation, value: status)
    }
}

/// A small capsule under the bar, on the same glass as the header pill: a spinner while checking, a ring that fills
/// with the series count while updating, then a check (or the bell, as on Updates, when there are new chapters).
private struct LibraryRefreshPill: View {
    var status: LibraryRefreshStatus
    var open: () -> Void

    var body: some View {
        switch status {
        case .checking:
            label("Checking for new chapters") {
                ProgressView().controlSize(.small).tint(Theme.secondary)
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
        case .updating(let count):
            let line = LibraryRefreshPolicy.progressLine(count)
            label(line) {
                ZStack {
                    Circle().stroke(Theme.raised, lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: count.fraction)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .padding(1)
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(line)
        case .done(let line, let opensUpdates):
            if opensUpdates {
                Button(action: open) {
                    label(line, chevron: true) {
                        Image(systemName: "bell.badge").foregroundStyle(Theme.accent)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(line)
                .accessibilityHint("Opens Updates")
            } else {
                label(line) {
                    Image(systemName: "checkmark").foregroundStyle(Theme.secondary)
                }
                .allowsHitTesting(false)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func label<Icon: View>(_ text: String, chevron: Bool = false, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 8) {
            icon()
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 16, height: 16)
            Text(text)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.label)
                .lineLimit(1)
                // The count rolls rather than the whole line swapping as each series answers.
                .contentTransition(.numericText())
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 36)
        .modifier(PillGlass())
        .contentShape(Capsule())
        // 44pt tap target around the 36pt capsule.
        .frame(minHeight: 44)
    }
}

/// Liquid Glass gets the system glass; Classic the header pill's fill over a blur, with its hairline border.
private struct PillGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *), Theme.usesGlass {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content
                .background(Theme.headerMenuFill, in: Capsule())
                .background(.ultraThinMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(Theme.tabBarBorder) }
                .shadow(color: Theme.tabBarShadow, radius: 12, y: 4)
        }
    }
}
