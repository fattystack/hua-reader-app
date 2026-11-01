import Observation
import SwiftUI

/// Whether a full-screen reader is on screen. The Library pauses its queries while one is: it stays alive under the
/// cover, and every save made while reading would otherwise refetch and rebuild it for nobody to see.
@MainActor @Observable
final class ReaderPresence {
    static let shared = ReaderPresence()

    /// One entry per reader on screen. A set rather than a count: a chapter swap can show the new reader before the
    /// old one has gone, and a second onAppear must not leave the Library paused after the reader closes.
    private var readers: Set<UUID> = []

    var isOpen: Bool { !readers.isEmpty }

    func opened(_ id: UUID) {
        if !readers.contains(id) { readers.insert(id) }
    }

    func closed(_ id: UUID) {
        if readers.contains(id) { readers.remove(id) }
    }
}

/// Reports a full-screen reader to `ReaderPresence` while it is on screen.
private struct FullScreenReaderMark: ViewModifier {
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { ReaderPresence.shared.opened(id) }
            .onDisappear { ReaderPresence.shared.closed(id) }
    }
}

extension View {
    /// Put on each full-screen reader (the page reader, the streamed reader and the novel reader) rather than on each
    /// place that presents one, so a new way into a reader can't forget to pause the Library.
    func fullScreenReader() -> some View { modifier(FullScreenReaderMark()) }
}
