import Foundation

/// One switch for iCloud (CloudKit) sync of library records, categories and reading progress.
enum CloudSync {
    static let enabledKey = "iCloudSyncEnabled"
    static let containerID = "iCloud.com.fattystack.mangoreader"

    // shortcut: false until the paid Apple Developer account, the iCloud container and the entitlement exist; flip it then (see README, "iCloud sync").
    static let isAvailable = false

    /// Read once at launch, so toggling takes effect on the next launch.
    static var isActive: Bool { isAvailable && UserDefaults.standard.bool(forKey: enabledKey) }
}
