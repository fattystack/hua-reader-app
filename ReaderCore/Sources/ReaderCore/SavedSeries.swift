import Foundation

/// Chapter-level progress for a series that is saved or streamed rather than downloaded.
public enum ChapterProgress {
    /// "Ch. 12 of 48", "Ch. 12" when the count is unknown, "48 chapters" before reading starts; nil when nothing is known.
    public static func text(read: Int, of count: Int) -> String? {
        if read > 0 { return count >= read ? "Ch. \(read) of \(count)" : "Ch. \(read)" }
        return count > 0 ? "\(count) \(count == 1 ? "chapter" : "chapters")" : nil
    }

    /// 1-based position of `id` in the series' chapter list; 0 when it is not there.
    public static func number(of id: String, in ids: [String]) -> Int {
        ids.firstIndex(of: id).map { $0 + 1 } ?? 0
    }
}

public struct BackupSavedSeries: Codable, Equatable, Sendable {
    public var serverID: String
    public var seriesID: String
    public var title: String
    public var thumbnailURL: String?
    public var addedAt: Date
    public var inLibrary: Bool
    public var lastChapter: Int
    public var chapterCount: Int
    /// "onHold" when the reader marked the series On Hold. Optional so older backups still decode.
    public var statusRaw: String?

    public init(
        serverID: String, seriesID: String, title: String, thumbnailURL: String?, addedAt: Date,
        inLibrary: Bool, lastChapter: Int, chapterCount: Int, statusRaw: String? = nil
    ) {
        self.serverID = serverID
        self.seriesID = seriesID
        self.title = title
        self.thumbnailURL = thumbnailURL
        self.addedAt = addedAt
        self.inLibrary = inLibrary
        self.lastChapter = lastChapter
        self.chapterCount = chapterCount
        self.statusRaw = statusRaw
    }
}
