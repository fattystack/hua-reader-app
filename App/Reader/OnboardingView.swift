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
            title: "Add comics from Files",
            text: "Import CBZ, ZIP and PDF files, or images, from Files or iCloud Drive. They are copied into your library to read offline."
        ),
        Step(
            icon: "folder",
            title: "Folders are coming soon",
            text: "Importing whole folders is planned. For now, pick several files at once to add them together."
        ),
        Step(
            icon: "server.rack",
            title: "Servers are coming soon",
            text: "Connecting to a server such as OPDS, Komga or Kavita is planned. Reader doesn't include any sources of its own."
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
