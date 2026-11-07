import SwiftUI

/// The logo on the page colour for a moment on every cold start, then a fade into the app. It picks up where the
/// system launch screen (the same colour, `LaunchBackground`) leaves off.
struct LaunchSplash: View {
    let onFinish: () -> Void
    @AppStorage("appearance") private var appearanceRaw = AppearancePreference.system.rawValue
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var logoShown = false
    @State private var leaving = false

    /// A first launch opens on the welcome page, which starts with the same logo, and UI tests skip it unless they ask.
    static var shouldShow: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-UITestShowSplash") { return true }
        if arguments.contains(where: { $0.hasPrefix("-UITest") }) { return false }
        return UserDefaults.standard.bool(forKey: "hasSeenOnboarding")
    }

    /// UI tests keep the splash until they tap it, so a slow simulator can't miss it.
    private static let holdsUntilTapped = ProcessInfo.processInfo.arguments.contains("-UITestShowSplash")

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(width: 136, height: 136)
                .scaleEffect(leaving ? 1.06 : logoShown ? 1 : 0.86)
                .opacity(logoShown ? 1 : 0)
        }
        .opacity(leaving ? 0 : 1)
        // The Appearance setting, from the first frame: Dark shows the grey page even when the system is Light.
        .environment(\.colorScheme, AppearancePreference(rawValue: appearanceRaw)?.colorScheme ?? systemScheme)
        .accessibilityElement()
        .accessibilityLabel("Mango Reader")
        // VoiceOver stays on the splash rather than reaching the Library behind it.
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("launch-splash")
        .onTapGesture {
            if Self.holdsUntilTapped { Task { await leave() } }
        }
        .task {
            if reduceMotion {
                logoShown = true
                if Self.holdsUntilTapped { return }
                try? await Task.sleep(for: .milliseconds(600))
            } else {
                withAnimation(.spring(duration: 0.6, bounce: 0.25)) { logoShown = true }
                if Self.holdsUntilTapped { return }
                try? await Task.sleep(for: .milliseconds(850))
            }
            await leave()
        }
    }

    private func leave() async {
        withAnimation(reduceMotion ? .easeOut(duration: 0.25) : .easeIn(duration: 0.3)) { leaving = true }
        try? await Task.sleep(for: .milliseconds(300))
        onFinish()
    }
}
