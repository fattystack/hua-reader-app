import Foundation

/// One switch for iCloud (CloudKit) sync of library records, categories and reading progress.
/// What syncs, what does not yet, and how to turn it on: docs/icloud-sync.md.
enum CloudSync {
    static let enabledKey = "iCloudSyncEnabled"
    /// Must match Reader/Reader.entitlements.
    static let containerID = "iCloud.com.fattystack.mangoreader"

    /// True only in builds signed with the iCloud entitlement: App/Local.xcconfig sets `READER_ICLOUD = YES`, which
    /// defines ICLOUD_SYNC (App/Signing.xcconfig). A free Personal Team cannot sign that entitlement, so it stays off.
    #if ICLOUD_SYNC
    static let isAvailable = true
    #else
    static let isAvailable = false
    #endif

    /// Read once at launch, so toggling takes effect on the next launch.
    static var isActive: Bool { isAvailable && UserDefaults.standard.bool(forKey: enabledKey) }

    /// Why the iCloud store did not open at this launch, when sync was on; the library then opened on this device only.
    @MainActor static var startFailure: String?
}
