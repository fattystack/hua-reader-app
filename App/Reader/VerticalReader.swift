import ReaderCore
import SwiftUI

struct VerticalReader: View {
    let pages: [StoredPage]
    /// One per page; nil shows a placeholder until the page is in, then the image loads when the URL arrives.
    let urls: [URL?]
    @Binding var page: Int
    var seekToken: Int
    var background: Color
    @Environment(\.displayScale) private var displayScale
    var onCenterTap: () -> Void

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(pages.enumerated()), id: \.offset) { index, stored in
                            let height = displayHeight(stored, width: geo.size.width)
                            FileImage(
                                url: urls[index],
                                maxPixel: min(8192, max(geo.size.width, height) * displayScale),
                                contentMode: .fit
                            )
                                .frame(width: geo.size.width, height: height)
                                .background(alignmentReader(index: index))
                                .id(index)
                                .onTapGesture(perform: onCenterTap)
                                .accessibilityLabel("Page \(index + 1) of \(pages.count)")
                                .accessibilityAddTraits(.isButton)
                                .accessibilityHint("Shows reader settings")
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .coordinateSpace(name: "vertical-reader")
                .onPreferenceChange(PageMinYKey.self) { frames in
                    let marker = geo.size.height / 3
                    let current = frames.filter { $0.value <= marker }.map(\.key).max() ?? 0
                    if current != page { page = current }
                }
                .task(id: seekToken) {
                    proxy.scrollTo(page, anchor: .top)
                }
            }
        }
        .background(background)
        .accessibilityAction(named: Text("Reader settings")) { onCenterTap() }
    }

    private func displayHeight(_ page: StoredPage, width: CGFloat) -> CGFloat {
        guard page.width > 0 else { return width * 1.4 }
        return width * CGFloat(page.height) / CGFloat(page.width)
    }

    private func alignmentReader(index: Int) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: PageMinYKey.self,
                value: [index: proxy.frame(in: .named("vertical-reader")).minY]
            )
        }
    }
}

private struct PageMinYKey: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}
