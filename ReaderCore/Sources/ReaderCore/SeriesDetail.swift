import Foundation

/// What a series page is allowed to show. A source that cannot do something leaves it false,
/// and the page hides that control instead of showing one that does nothing.
public struct SeriesDetailCapabilities: Equatable, Sendable {
    /// Saving the series without downloading it. A file already in the library has no separate save.
    public var library: Bool
    /// Long-press on Add to Library offers the same add or remove as the button.
    public var libraryLongPress: Bool
    /// Chapter downloads. A chapter that has no file still hides its own button.
    public var downloads: Bool
    public var share: Bool
    public var tracking: Bool
    /// Newest/oldest toggle. A single local file has nothing to reorder.
    public var sort: Bool
    /// Once every chapter is finished, offer the last one again. Server lists hide the button instead.
    public var readAgainWhenFinished: Bool
    /// The source lists the newest chapter first. Komga and Kavita list the oldest first.
    public var storedNewestFirst: Bool

    public init(
        library: Bool, libraryLongPress: Bool, downloads: Bool, share: Bool, tracking: Bool,
        sort: Bool, readAgainWhenFinished: Bool, storedNewestFirst: Bool
    ) {
        self.library = library
        self.libraryLongPress = libraryLongPress
        self.downloads = downloads
        self.share = share
        self.tracking = tracking
        self.sort = sort
        self.readAgainWhenFinished = readAgainWhenFinished
        self.storedNewestFirst = storedNewestFirst
    }

    public static let local = SeriesDetailCapabilities(
        library: false, libraryLongPress: false, downloads: false, share: false, tracking: true,
        sort: false, readAgainWhenFinished: true, storedNewestFirst: false
    )
    public static let komga = SeriesDetailCapabilities(
        library: true, libraryLongPress: true, downloads: true, share: true, tracking: true,
        sort: true, readAgainWhenFinished: false, storedNewestFirst: false
    )
    /// Kavita can download a chapter only when the feed actually offers a file. The page asks per chapter.
    public static let kavita = SeriesDetailCapabilities(
        library: true, libraryLongPress: true, downloads: true, share: false, tracking: false,
        sort: true, readAgainWhenFinished: false, storedNewestFirst: false
    )
    public static let external = SeriesDetailCapabilities(
        library: true, libraryLongPress: true, downloads: true, share: false, tracking: false,
        sort: true, readAgainWhenFinished: false, storedNewestFirst: true
    )
}

public enum SeriesReadState: Equatable, Sendable {
    case unread
    case inProgress
    case read

    public init(_ progress: ReadingProgress) {
        switch progress {
        case .unread: self = .unread
        case .reading: self = .inProgress
        case .finished: self = .read
        }
    }

    /// Chapter-list wording. Page numbers stay in the reader; the series page only says where the chapter stands.
    public var label: String {
        switch self {
        case .unread: "Unread"
        case .inProgress: "Reading"
        case .read: "Read"
        }
    }
}

extension KomgaBook {
    /// Unread when the server has no progress, in progress while a page is saved, read when it is marked complete.
    public var seriesReadState: SeriesReadState {
        guard let progress = readProgress else { return .unread }
        return progress.completed ? .read : .inProgress
    }
}

/// One chapter on a series page, reduced to the id and the read state the resume button needs.
public protocol SeriesChapterProviding {
    var chapterID: String { get }
    var seriesReadState: SeriesReadState { get }
}

extension KomgaBook: SeriesChapterProviding {
    public var chapterID: String { id }
}

/// A local file. Its reading progress is the chapter's state; the page inside the file stays with the reader.
public struct LocalSeriesChapter: SeriesChapterProviding, Equatable, Sendable {
    public var chapterID: String
    public var seriesReadState: SeriesReadState

    public init(id: String, progress: ReadingProgress) {
        chapterID = id
        seriesReadState = SeriesReadState(progress)
    }
}

/// A source chapter that does not report progress, so it is unread until the reader learns otherwise.
public struct UnreadSeriesChapter: SeriesChapterProviding, Equatable, Sendable {
    public var chapterID: String
    public var seriesReadState: SeriesReadState { .unread }

    public init(chapterID: String) { self.chapterID = chapterID }
}

/// A Kavita (or other feed) chapter. The last chapter title stored for the series is the one in progress.
public struct TitledSeriesChapter: SeriesChapterProviding, Equatable, Sendable {
    public var chapterID: String
    public var title: String
    public var seriesReadState: SeriesReadState

    public init(id: String, title: String, lastReadTitle: String?) {
        chapterID = id
        self.title = title
        seriesReadState = lastReadTitle.map { $0 == title } == true ? .inProgress : .unread
    }
}

public enum SeriesResumeVerb: Equatable, Sendable {
    case start
    case resume
    case readAgain
}

/// The words on Continue/Start. Each source keeps the label it already used.
public struct SeriesResumeTitles: Equatable, Sendable {
    public var start: String
    public var resume: String
    public var again: String

    public init(start: String, resume: String, again: String) {
        self.start = start
        self.resume = resume
        self.again = again
    }

    public static let local = SeriesResumeTitles(start: "Read", resume: "Continue", again: "Read again")
    public static let komga = SeriesResumeTitles(start: "Start", resume: "Resume", again: "Read again")
    public static let streaming = SeriesResumeTitles(start: "Start", resume: "Continue", again: "Read again")

    public func label(for verb: SeriesResumeVerb) -> String {
        switch verb {
        case .start: start
        case .resume: resume
        case .readAgain: again
        }
    }
}

public struct SeriesResumeTarget: Equatable, Sendable {
    public var id: String
    public var verb: SeriesResumeVerb

    public init(id: String, verb: SeriesResumeVerb) {
        self.id = id
        self.verb = verb
    }

    public func title(_ titles: SeriesResumeTitles) -> String { titles.label(for: verb) }
}

public enum SeriesChapterOrder {
    /// Reading order is oldest first. A source that stores the newest first is reversed; the others are already oldest first.
    public static func readingOrder<Chapter>(_ chapters: [Chapter], storedNewestFirst: Bool) -> [Chapter] {
        storedNewestFirst ? Array(chapters.reversed()) : chapters
    }

    /// `showNewestFirst` is the sort toggle. The list flips only when that disagrees with the stored order.
    public static func displayed<Chapter>(_ chapters: [Chapter], storedNewestFirst: Bool, showNewestFirst: Bool) -> [Chapter] {
        storedNewestFirst == showNewestFirst ? chapters : Array(chapters.reversed())
    }
}

public enum SeriesResume {
    /// The chapter Continue opens, in reading order: the last one still in progress, else the first unread.
    /// `readAgain` offers the last chapter when every chapter is finished; otherwise the button is absent.
    public static func target(in chapters: [SeriesChapterState], readAgain: Bool) -> SeriesResumeTarget? {
        if let current = chapters.last(where: { $0.read == .inProgress }) {
            return SeriesResumeTarget(id: current.id, verb: .resume)
        }
        if let next = chapters.first(where: { $0.read == .unread }) {
            return SeriesResumeTarget(id: next.id, verb: .start)
        }
        if readAgain, let last = chapters.last {
            return SeriesResumeTarget(id: last.id, verb: .readAgain)
        }
        return nil
    }

    public static func target<Chapter: SeriesChapterProviding>(
        in chapters: [Chapter], storedNewestFirst: Bool, readAgain: Bool
    ) -> SeriesResumeTarget? {
        let ordered = SeriesChapterOrder.readingOrder(chapters, storedNewestFirst: storedNewestFirst)
        return target(in: ordered.map { SeriesChapterState(id: $0.chapterID, read: $0.seriesReadState) }, readAgain: readAgain)
    }
}

public struct SeriesChapterState: Equatable, Sendable {
    public var id: String
    public var read: SeriesReadState

    public init(id: String, read: SeriesReadState) {
        self.id = id
        self.read = read
    }
}

public enum SeriesDetailCopy {
    public static func heading(count: Int) -> String {
        "\(count) \(count == 1 ? "Chapter" : "Chapters")"
    }

    public static func sortValue(newestFirst: Bool) -> String {
        newestFirst ? "Newest first" : "Oldest first"
    }

    public static func libraryHint(inLibrary: Bool) -> String {
        inLibrary ? "Removes the series from your Library" : "Saves the series without downloading it"
    }
}

/// Whether a chapter row shows a download control. Hidden when the source cannot download, or this chapter has no file and is not already fetched.
public enum SeriesDownloadOffer: Equatable, Sendable {
    case hidden
    case ready
    case busy
    case done

    public static func offer(sourceDownloads: Bool, canFetch: Bool, status: ChapterDownloadStatus) -> SeriesDownloadOffer {
        guard sourceDownloads else { return .hidden }
        if !canFetch && status == .notDownloaded { return .hidden }
        switch status {
        case .notDownloaded: return .ready
        case .inProgress: return .busy
        case .downloaded: return .done
        }
    }
}
