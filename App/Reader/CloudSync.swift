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
    static let isBuiltIn = true
    #else
    static let isBuiltIn = false
    #endif

    /// The iCloud sync switch can be turned on. False under tests whatever the build: a UI test's seeding deletes the
    /// library, and through a CloudKit store that delete would reach every device on the account.
    static let isAvailable = isBuiltIn && !underTest

    /// Create backup saves into iCloud Drive when the device is signed in. Off under tests, so test runs don't fill the
    /// user's iCloud Drive with backups, unless the launch asks for it with `-UITestICloudBackup`.
    static let backupsUseICloud: Bool = {
        guard isBuiltIn else { return false }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITestICloudBackup") { return true }
        #endif
        return !underTest
    }()

    /// Read once at launch, so toggling takes effect on the next launch.
    static var isActive: Bool { isAvailable && UserDefaults.standard.bool(forKey: enabledKey) }

    /// Why the iCloud store did not open at this launch, when sync was on; the library then opened on this device only.
    @MainActor static var startFailure: String?

    /// A UI test launch (`-UITest…` arguments), or the app hosting the unit tests. Such launches also open their own
    /// store file (`ReaderApp.openStore`), never the one a CloudKit mirror may export from.
    static let underTest: Bool = {
        #if DEBUG
        let process = ProcessInfo.processInfo
        return process.arguments.contains { $0.hasPrefix("-UITest") } || process.environment["XCTestConfigurationFilePath"] != nil
        #else
        return false
        #endif
    }()
}
