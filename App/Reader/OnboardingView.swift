import SwiftUI

/// Three-screen first-launch intro. `onFinish(true)` means the user chose to import right away.
struct OnboardingView: View {
    let onFinish: (_ importNow: Bool) -> Void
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
            title: "Komga, Kavita, and extensions",
            text: "Connect a Komga or Kavita server. Add extensions with a repository link you provide. Reader does not include a repository."
        ),
        Step(
            icon: "list.clipboard",
            title: "Tracking and progress",
            text: "AniList and MyAnimeList record a finished chapter for a series you link. Progress is kept by chapter."
        ),
    ]

    private var isLast: Bool { page == Self.steps.count - 1 }

    var body: some View {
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
                            .font(.title.bold())
                            .multilineTextAlignment(.center)
                        Text(step.text)
                            .font(.body)
                            .foregroundStyle(.secondary)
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
                Text(isLast ? "Import Files" : "Next")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal, 32)
            .padding(.bottom, isLast ? 8 : 24)
            if isLast {
                Button("Get started") { onFinish(false) }
                    .padding(.bottom, 16)
            }
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
    }
}
