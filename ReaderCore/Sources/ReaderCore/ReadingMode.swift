import Foundation

public enum ReadingMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case ltr
    case rtl
    /// The continuous strip, every page as wide as the screen with no gap between them. Shown as Webtoon.
    /// The raw value is the one stored since the first release, when this was the only vertical mode.
    case vertical
    /// Pages stacked top to bottom, each fitted to the screen, snapping one page at a time. Shown as Vertical.
    case verticalPaged

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .ltr: "Left to right"
        case .rtl: "Right to left"
        case .vertical: "Webtoon"
        case .verticalPaged: "Vertical"
        }
    }

    public var hint: String {
        switch self {
        case .ltr: "Comics"
        case .rtl: "Manga"
        case .vertical: "Webtoon"
        case .verticalPaged: "Pages"
        }
    }

    /// True for both strips: pages are stacked and the reader scrolls down.
    public var isVertical: Bool {
        switch self {
        case .vertical, .verticalPaged: true
        case .ltr, .rtl: false
        }
    }

    /// UserDefaults key for the default reading mode of new imports. Missing or unknown means automatic.
    public static let defaultPreferenceKey = "defaultReadingMode"

    /// The mode a new import starts in: the user's fixed choice, else what the book says about itself and its page
    /// shapes (`detected`), falling back to manga order.
    public static func forNewImport(preference: String?, pages: [PixelSize], hints: SeriesReadingHints = .none) -> ReadingMode {
        preference.flatMap(ReadingMode.init(rawValue:)) ?? detected(hints: hints, pages: pages, fallback: .rtl).mode
    }

    /// New imports default to manga order, or vertical when most pages are tall strips.
    /// A page counts as tall when its height is more than 2.2× its width. A missing
    /// width counts as tall, matching the previous reader's division-by-zero behavior.
    public static func suggested(for pages: [PixelSize]) -> ReadingMode {
        guard !pages.isEmpty else { return .rtl }
        let tall = pages.reduce(into: 0) { count, page in
            let ratio = page.width <= 0 ? Double.infinity : Double(page.height) / Double(page.width)
            if ratio > 2.2 { count += 1 }
        }
        return Double(tall) / Double(pages.count) > 0.6 ? .vertical : .rtl
    }
}

public struct StoredPage: Codable, Equatable, Sendable {
    public var file: String
    public var width: Int
    public var height: Int

    public init(file: String, width: Int, height: Int) {
        self.file = file
        self.width = width
        self.height = height
    }

    public var pixelSize: PixelSize { PixelSize(width: width, height: height) }
}

public struct ComicManifest: Codable, Equatable, Sendable {
    public var version: Int
    public var pages: [StoredPage]

    public init(pages: [StoredPage]) {
        self.version = 1
        self.pages = pages
    }

    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> ComicManifest {
        try JSONDecoder().decode(ComicManifest.self, from: data)
    }
}

public enum ReadingProgress: Equatable, Sendable {
    case unread
    case reading(percent: Int)
    case finished

    public static func make(lastPage: Int, pageCount: Int, hasBeenRead: Bool) -> ReadingProgress {
        guard hasBeenRead, pageCount > 0 else { return .unread }
        let percent = Int((Double(lastPage + 1) / Double(pageCount) * 100).rounded())
        let clamped = min(100, max(0, percent))
        if clamped >= 100 { return .finished }
        return .reading(percent: clamped)
    }

    public var label: String {
        switch self {
        case .unread: "New"
        case .finished: "Finished"
        case .reading(let percent): "\(percent)%"
        }
    }

    /// 0...1 for the cover progress bar. Unread comics draw no bar.
    public var fraction: Double? {
        switch self {
        case .unread: nil
        case .finished: 1
        case .reading(let percent): Double(percent) / 100
        }
    }
}
