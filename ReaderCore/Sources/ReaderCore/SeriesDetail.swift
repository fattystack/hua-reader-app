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

/// The last chapter opened on a source that keeps no progress of its own (an installed extension).
public struct LastReadChapter: Equatable, Sendable {
    public var title: String
    /// 1-based place in reading order when it was opened; 0 when unknown. Used when the title is no longer listed.
    public var position: Int
    /// The reader reached the chapter's last page.
    public var finished: Bool

    public init(title: String, position: Int, finished: Bool) {
        self.title = title
        self.position = position
        self.finished = finished
    }
}

/// Continue for a series that remembers the chapter read last: it stays in progress until its last page, and once that is
/// reached Continue moves on to the next chapter. Which chapters are read is kept per chapter (`ChapterReadLog`), never
/// worked out from this: reading a chapter says nothing about the ones before it.
public enum LastReadResume {
    /// Where `last` sits in `titles` (reading order): by title, else by its saved position; nil when neither fits.
    public static func index(of last: LastReadChapter?, in titles: [String]) -> Int? {
        guard let last else { return nil }
        if let match = titles.lastIndex(of: last.title) { return match }
        let byPosition = last.position - 1
        return titles.indices.contains(byPosition) ? byPosition : nil
    }

    /// The chapter Start/Continue opens: the chapter read last while it is unfinished, else the first chapter after it
    /// that is not read (`isRead`, by id). Start, before anything was read here, opens the first chapter not read.
    /// Nil when there are no chapters, or none is left to open.
    public static func target(
        ids: [String], titles: [String], last: LastReadChapter?, isRead: (String) -> Bool = { _ in false }
    ) -> SeriesResumeTarget? {
        guard !ids.isEmpty else { return nil }
        guard let current = index(of: last, in: titles), current < ids.count else {
            return ids.first { !isRead($0) }.map { SeriesResumeTarget(id: $0, verb: .start) }
        }
        if last?.finished != true { return SeriesResumeTarget(id: ids[current], verb: .resume) }
        return ids[(current + 1)...].first { !isRead($0) }.map { SeriesResumeTarget(id: $0, verb: .resume) }
    }
}

public enum SeriesDetailCopy {
    /// "248 chapters", the v4 list header.
    public static func heading(count: Int) -> String {
        "\(count) \(count == 1 ? "chapter" : "chapters")"
    }

    public static func sortValue(newestFirst: Bool) -> String {
        newestFirst ? "Newest first" : "Oldest first"
    }

    /// What VoiceOver reads on the sort/filter button: the order, then "Downloaded" while that filter is on.
    public static func sortFilterValue(newestFirst: Bool?, downloadedOnly: Bool) -> String {
        var parts: [String] = []
        if let newestFirst { parts.append(sortValue(newestFirst: newestFirst)) }
        if downloadedOnly { parts.append("Downloaded") }
        return parts.joined(separator: ", ")
    }

    /// "Page 14 of 22" for the chapter in progress; `page` is 1-based.
    public static func pageText(page: Int, of count: Int) -> String {
        count > 0 ? "Page \(page) of \(count)" : "Page \(page)"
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

/// The one Continue button on the v4 series page.
public enum SeriesContinueLabel {
    /// "Start reading" for an unread series, "Continue Ch. 112" (or just "Continue") while one is under way, "Read again" once every chapter is read.
    public static func text(verb: SeriesResumeVerb, chapterTitle: String?) -> String {
        switch verb {
        case .start: "Start reading"
        case .readAgain: "Read again"
        case .resume: chapterTitle.flatMap(shortTitle).map { "Continue \($0)" } ?? "Continue"
        }
    }

    /// "Ch. 112" from "Chapter 112: The Fall" or "Ch.112", "Vol. 3" from "Fixture Volume 3"; nil when the title has no numbered chapter or volume.
    public static func shortTitle(_ title: String) -> String? {
        let tokens = tokens(title)
        let chapterWords: Set<String> = ["chapter", "chap", "ch", "episode", "ep"]
        let volumeWords: Set<String> = ["volume", "vol", "v"]
        for (index, token) in tokens.enumerated() where index + 1 < tokens.count {
            let next = tokens[index + 1]
            guard next.first?.isNumber == true else { continue }
            if chapterWords.contains(token) { return "Ch. \(next)" }
            if volumeWords.contains(token) { return "Vol. \(next)" }
        }
        return nil
    }

    /// Lowercased runs of letters and runs of digits (a decimal point inside a number stays, "12.5"); everything else separates.
    private static func tokens(_ title: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var numeric = false
        func flush() {
            let trimmed = current.hasSuffix(".") ? String(current.dropLast()) : current
            if !trimmed.isEmpty { tokens.append(trimmed) }
            current = ""
        }
        for character in title.lowercased() {
            if character.isLetter {
                if numeric { flush() }
                numeric = false
                current.append(character)
            } else if character.isNumber {
                if !numeric { flush() }
                numeric = true
                current.append(character)
            } else if character == ".", numeric, !current.isEmpty, !current.contains(".") {
                current.append(character)
            } else {
                flush()
                numeric = false
            }
        }
        flush()
        return tokens
    }
}

/// What the Download button on the series page offers, in the order the panel lists them.
public enum SeriesDownloadScope: CaseIterable, Hashable, Sendable {
    case nextOne
    case nextFive
    case nextTen
    case unread
    case all

    /// How many chapters a Next scope queues at most; nil for Unread and All.
    public var limit: Int? {
        switch self {
        case .nextOne: 1
        case .nextFive: 5
        case .nextTen: 10
        case .unread, .all: nil
        }
    }

    public var title: String {
        switch self {
        case .nextOne: "Next chapter"
        case .nextFive: "Next 5 chapters"
        case .nextTen: "Next 10 chapters"
        case .unread: "All unread chapters"
        case .all: "All chapters"
        }
    }
}

/// One chapter as the Download menu sees it: its read state and whether a copy is on the device or on its way.
public struct SeriesDownloadCandidate: Equatable, Sendable {
    public var id: String
    public var read: SeriesReadState
    public var status: ChapterDownloadStatus

    /// On the device or queued: every scope skips it.
    public var downloaded: Bool { status != .notDownloaded }

    public init(id: String, read: SeriesReadState, status: ChapterDownloadStatus) {
        self.id = id
        self.read = read
        self.status = status
    }

    public init(id: String, read: SeriesReadState, downloaded: Bool) {
        self.init(id: id, read: read, status: downloaded ? .downloaded : .notDownloaded)
    }
}

/// What one row of the Download panel says. A row with nothing to queue still says why, so it never reads as blocked.
public enum SeriesDownloadAvailability: Equatable, Sendable {
    /// Tapping queues this many chapters.
    case ready(Int)
    /// Everything the row covers is already queued or downloading.
    case queued
    /// Everything the row covers is on the device.
    case downloaded
    /// Every chapter is read, so there is no next or unread chapter.
    case allRead
    /// No chapters yet: the list is still loading.
    case empty

    public var count: Int {
        if case .ready(let count) = self { return count }
        return 0
    }
}

/// Builds the Download panel's rows from chapters given one at a time in reading order, so a long list needs no array of candidates.
public struct SeriesDownloadTally: Sendable {
    private struct Count: Sendable {
        var covered = 0
        var missing = 0
        var queued = 0

        mutating func add(_ status: ChapterDownloadStatus) {
            covered += 1
            if status == .notDownloaded { missing += 1 }
            if status == .inProgress { queued += 1 }
        }

        func row(limit: Int?) -> SeriesDownloadAvailability {
            if covered == 0 { return .allRead }
            if missing > 0 { return .ready(limit.map { min($0, missing) } ?? missing) }
            return queued > 0 ? .queued : .downloaded
        }
    }

    private var total = 0
    private var all = Count()
    private var unread = Count()
    /// From the chapter Continue opens to the end: what the Next rows pick from.
    private var ahead = Count()

    public init() {}

    /// `ahead` is true from the chapter Continue opens to the end; Next counts from there.
    public mutating func add(read: SeriesReadState, status: ChapterDownloadStatus, ahead isAhead: Bool) {
        total += 1
        all.add(status)
        if read != .read { unread.add(status) }
        if isAhead { ahead.add(status) }
    }

    public func availability(_ scope: SeriesDownloadScope) -> SeriesDownloadAvailability {
        guard total > 0 else { return .empty }
        switch scope {
        case .all: return all.row(limit: nil)
        case .unread: return unread.row(limit: nil)
        case .nextOne, .nextFive, .nextTen: return ahead.row(limit: scope.limit)
        }
    }

    public var rows: [SeriesDownloadScope: SeriesDownloadAvailability] {
        Dictionary(uniqueKeysWithValues: SeriesDownloadScope.allCases.map { ($0, availability($0)) })
    }
}

public enum SeriesDownloadPick {
    /// The chapter ids a scope downloads, from `chapters` in reading order. Chapters already downloaded or downloading are skipped.
    /// Next N counts from the chapter Continue would open (the one in progress, else the first unread) and reaches past the
    /// chapters already here: with 1 to 3 downloaded, Next 5 is 4 to 8, and tapping it again queues 9 to 13.
    /// Nothing when every chapter is read.
    public static func ids(_ scope: SeriesDownloadScope, in chapters: [SeriesDownloadCandidate]) -> [String] {
        ids(scope, in: chapters, start: resumeIndex(in: chapters))
    }

    /// The same, with Next counted from `resumeID`, the chapter Continue opens, for a page whose Continue follows the
    /// chapter read last rather than the read states. Nil `resumeID` (the last chapter is finished): Next has nothing.
    public static func ids(_ scope: SeriesDownloadScope, in chapters: [SeriesDownloadCandidate], resumeID: String?) -> [String] {
        ids(scope, in: chapters, start: position(of: resumeID, in: chapters))
    }

    private static func ids(_ scope: SeriesDownloadScope, in chapters: [SeriesDownloadCandidate], start: Int?) -> [String] {
        switch scope {
        case .all:
            return chapters.filter { !$0.downloaded }.map(\.id)
        case .unread:
            return chapters.filter { !$0.downloaded && $0.read != .read }.map(\.id)
        case .nextOne, .nextFive, .nextTen:
            guard let start else { return [] }
            return Array(chapters[start...].filter { !$0.downloaded }.prefix(scope.limit ?? 0).map(\.id))
        }
    }

    /// Every row of the Download panel, in one pass after finding where Continue opens.
    public static func availability(in chapters: [SeriesDownloadCandidate]) -> [SeriesDownloadScope: SeriesDownloadAvailability] {
        availability(in: chapters, start: resumeIndex(in: chapters))
    }

    /// The same, with Next counted from `resumeID` as in `ids(_:in:resumeID:)`.
    public static func availability(
        in chapters: [SeriesDownloadCandidate], resumeID: String?
    ) -> [SeriesDownloadScope: SeriesDownloadAvailability] {
        availability(in: chapters, start: position(of: resumeID, in: chapters))
    }

    private static func availability(
        in chapters: [SeriesDownloadCandidate], start: Int?
    ) -> [SeriesDownloadScope: SeriesDownloadAvailability] {
        var tally = SeriesDownloadTally()
        for (index, chapter) in chapters.enumerated() {
            tally.add(read: chapter.read, status: chapter.status, ahead: start.map { index >= $0 } ?? false)
        }
        return tally.rows
    }

    /// Where `id` sits in `chapters`; nil for a nil id or one that is not listed.
    private static func position(of id: String?, in chapters: [SeriesDownloadCandidate]) -> Int? {
        guard let id else { return nil }
        return chapters.firstIndex { $0.id == id }
    }

    /// Where Continue opens in `chapters`; nil when every chapter is read.
    private static func resumeIndex(in chapters: [SeriesDownloadCandidate]) -> Int? {
        let states = chapters.map { SeriesChapterState(id: $0.id, read: $0.read) }
        guard let target = SeriesResume.target(in: states, readAgain: false) else { return nil }
        return chapters.firstIndex { $0.id == target.id }
    }
}

public enum SeriesMarkRead {
    /// The chapters before `id` in reading order that are not read yet: what "Mark previous as read" marks.
    public static func previous(of id: String, in chapters: [SeriesChapterState]) -> [String] {
        guard let index = chapters.firstIndex(where: { $0.id == id }) else { return [] }
        return chapters[..<index].filter { $0.read != .read }.map(\.id)
    }
}
