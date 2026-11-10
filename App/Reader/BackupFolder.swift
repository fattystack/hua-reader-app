import Foundation
import ReaderCore

/// Where Create backup saves, without asking: Backups in Reader's iCloud Drive folder when this build has iCloud
/// (`CloudSync.backupsUseICloud`) and the device is signed in to iCloud Drive, otherwise Backups in Reader's On My
/// iPhone folder (Documents is shown in Files through `UIFileSharingEnabled`). Both are folders the user can open in
/// the Files app.
enum BackupFolder {
    struct Saved: Sendable {
        let file: URL
        let inICloud: Bool
        /// iCloud was there but the move into it failed, so the backup went to this device instead.
        let iCloudError: String?

        var folder: URL { file.deletingLastPathComponent() }
    }

    /// Moves a finished backup from `temporary` into the folder, named for the day ("Reader 2026-11-05.huabk").
    /// `prefix` and `fileExtension` name other files kept beside the backups, such as an LNReader export. Looking up
    /// and writing to iCloud can block, so call this off the main actor.
    static func save(
        _ temporary: URL, date: Date, prefix: String = "Reader", fileExtension: String = BackupArchive.fileExtension
    ) throws -> Saved {
        var iCloudError: String?
        if CloudSync.backupsUseICloud, let container = FileManager.default.url(forUbiquityContainerIdentifier: CloudSync.containerID) {
            do {
                let target = try destination(
                    in: container.appendingPathComponent("Documents", isDirectory: true), date: date, prefix: prefix, fileExtension: fileExtension
                )
                try FileManager.default.setUbiquitous(true, itemAt: temporary, destinationURL: target)
                return Saved(file: target, inICloud: true, iCloudError: nil)
            } catch {
                iCloudError = error.localizedDescription
            }
        }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let target = try destination(in: documents, date: date, prefix: prefix, fileExtension: fileExtension)
        try FileManager.default.moveItem(at: temporary, to: target)
        return Saved(file: target, inICloud: false, iCloudError: iCloudError)
    }

    private static func destination(in documents: URL, date: Date, prefix: String, fileExtension: String) throws -> URL {
        let folder = documents.appendingPathComponent(BackupArchive.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = BackupArchive.fileName(for: date, prefix: prefix, fileExtension: fileExtension) { name in
            // An iCloud file not downloaded to this device can still show up as ".name.icloud".
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
                || FileManager.default.fileExists(atPath: folder.appendingPathComponent(".\(name).icloud").path)
        }
        return folder.appendingPathComponent(name)
    }

    /// Runs `body` on a coordinated read of `url`. A backup made on another device can be in iCloud Drive without
    /// being downloaded here; the coordinated read downloads it first, and waits for a sync in progress to finish
    /// writing it. Blocks, so call this off the main actor. `url` must already be open for reading (security scope).
    static func read<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = Result { try body(readURL) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    /// Opens the folder in the Files app.
    static func filesAppURL(_ folder: URL) -> URL? {
        URL(string: "shareddocuments://" + folder.path(percentEncoded: true))
    }
}
