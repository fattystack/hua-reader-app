import SwiftUI

/// First-launch intro: a welcome page with the logo, then three screens. `onFinish(true)` means the user chose to import
/// right away.
struct OnboardingView: View {
    let onFinish: (_ importNow: Bool) -> Void
    @State private var started = false
    @State private var page = 0

    private struct Step {
        let icon: String
        let title: String
        let text: String
    }

    private static let steps = [
        Step(
            icon: "doc.on.doc",
            title: "Files on this device",
            text: "Import CBZ, ZIP, PDF, and images from Files. They are copied into the library on this device."
        ),
        Step(
            icon: "server.rack",
            title: "Komga and Kavita",
            text: "Connect a Komga or Kavita server."
        ),
        Step(
            icon: "list.clipboard",
            title: "Tracking and progress",
            text: "AniList and MyAnimeList record a finished chapter for a series you link. Progress is kept by chapter."
        ),
    ]

    private var isLast: Bool { page == Self.steps.count - 1 }

    var body: some View {
        ZStack {
            if started {
                stepPages.transition(.opacity)
            } else {
                WelcomePage { withAnimation(.easeInOut(duration: 0.3)) { started = true } }
                    .transition(.opacity)
            }
        }
    }

    private var stepPages: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip") { onFinish(false) }
                    .padding()
            }
            TabView(selection: $page) {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                    VStack(spacing: 16) {
                        Image(systemName: step.icon)
                            .font(.system(size: 72))
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                        Text(step.title)
                            .font(.title.weight(.semibold))
                            .multilineTextAlignment(.center)
                        Text(step.text)
                            .font(.body)
                            .foregroundStyle(Theme.tertiary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 32)
                    .tag(index)
                }
            }
            .tabViewStyle(.page)
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            Button {
                if isLast { onFinish(true) } else { withAnimation { page += 1 } }
            } label: {
                Text(isLast ? "Import files" : "Next")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .accentButton()
            .padding(.horizontal, 32)
            .padding(.bottom, isLast ? 8 : 24)
            if isLast {
                Button("Get started") { onFinish(false) }
                    .padding(.bottom, 16)
            }
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
    }
}

/// The first thing a new install shows: the logo alone in the middle of the page, as `LaunchSplash` shows it on every
/// other cold start, then it rises to make room for a greeting and a button.
private struct WelcomePage: View {
    let onStart: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var logoShown = false
    @State private var textShown = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(width: 136, height: 136)
                .scaleEffect(logoShown ? 1 : 0.86)
                .opacity(logoShown ? 1 : 0)
                .accessibilityHidden(true)
            if textShown {
                VStack(spacing: 10) {
                    // Broken before the name, so it sits inside the side margins as two even lines rather than
                    // running edge to edge or leaving "Reader" alone on a second line.
                    Text("Welcome to\nHua Reader")
                        .font(.largeTitle.weight(.bold))
                        .accessibilityLabel("Welcome to Hua Reader")
                    Text("Read the comics and manga you already have. A few screens to get you set up.")
                        .font(.body)
                        // Tertiary, not secondary: body text keeps 4.5:1 on the page in both appearances.
                        .foregroundStyle(Theme.tertiary)
                }
                .multilineTextAlignment(.center)
                .padding(.top, 32)
                .padding(.horizontal, 32)
                .transition(.opacity.combined(with: .offset(y: 12)))
            }
            Spacer()
            if textShown {
                Spacer()
                Button(action: onStart) {
                    Text("Continue")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .accentButton()
                .padding(.horizontal, 32)
                .padding(.bottom, 24)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
        .task {
            if reduceMotion {
                logoShown = true
                textShown = true
                return
            }
            withAnimation(.spring(duration: 0.6, bounce: 0.25)) { logoShown = true }
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation(.spring(duration: 0.6, bounce: 0.1)) { textShown = true }
        }
    }
}
