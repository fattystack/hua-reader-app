import Foundation

/// The two More-tab switches. Every "should this be recorded / may this hit the network?" decision reads them here.
enum Privacy {
    static let incognitoKey = "incognitoMode"
    static let downloadedOnlyKey = "downloadedOnly"

    /// False in incognito: reading must not change lastPage, lastReadAt, history or server read progress.
    static var recordsProgress: Bool { !UserDefaults.standard.bool(forKey: incognitoKey) }
    static var offlineOnly: Bool { UserDefaults.standard.bool(forKey: downloadedOnlyKey) }
}
