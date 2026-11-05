import SwiftUI

/// The glass every tab's chrome floats on: Library's ☰ pill and refresh pill, Browse's switcher and globe. Liquid Glass
/// gets the system glass; Classic draws the header pill's fill (rgba(44,44,46,0.88) in Dark) over a blur, with a 1pt
/// white 8% border, like the floating tab bar.
struct ChromeGlass<S: InsettableShape>: ViewModifier {
    var shape: S
    /// Glass that reacts to touch, for chrome that is itself a button.
    var interactive = false
    /// Classic only: a soft shadow for chrome floating over content rather than sitting in the bar.
    var shadow = false

    func body(content: Content) -> some View {
        if #available(iOS 26, *), Theme.usesGlass {
            content.glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            content
                .background(Theme.headerMenuFill, in: shape)
                .background(.ultraThinMaterial, in: shape)
                .overlay { shape.strokeBorder(Theme.tabBarBorder) }
                .shadow(color: shadow ? Theme.tabBarShadow : .clear, radius: shadow ? 12 : 0, y: shadow ? 4 : 0)
        }
    }
}

extension View {
    func chromeGlass<S: InsettableShape>(in shape: S, interactive: Bool = false, shadow: Bool = false) -> some View {
        modifier(ChromeGlass(shape: shape, interactive: interactive, shadow: shadow))
    }

    /// Chrome pinned under the bar, such as Browse's switcher or Library's search field. With Liquid Glass the bar's
    /// scroll edge blur extends under it, so content scrolling behind the glass fades as it does under the bar. Classic
    /// bars have no such blur, so the row sits on a band of the page instead.
    @ViewBuilder
    func topChrome<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        let bar = bar().frame(maxWidth: .infinity)
        if #available(iOS 26, *), Theme.usesGlass {
            safeAreaBar(edge: .top, spacing: 0) { bar }
        } else {
            safeAreaInset(edge: .top, spacing: 0) { bar.background(Theme.background) }
        }
    }
}

/// The in-page search field of Browse and Library: a 44pt field on the card colour with r12 corners, a magnifier and a
/// clear button. The prompt is also its accessibility label.
struct ThemedSearchField: View {
    @Binding var text: String
    let prompt: String
    var focus: FocusState<Bool>.Binding
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .font(.body)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused(focus)
                .onSubmit(onSubmit)
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 32, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear text")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, text.isEmpty ? 12 : 4)
        .frame(height: 44)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
    }
}
