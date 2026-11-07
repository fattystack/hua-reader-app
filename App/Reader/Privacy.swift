import Foundation

/// The More-tab Incognito switch. Every "should this be recorded?" decision reads it here.
enum Privacy {
    static let incognitoKey = "incognitoMode"

    /// False in incognito: reading must not change lastPage, lastReadAt, history or server read progress.
    static var recordsProgress: Bool { !UserDefaults.standard.bool(forKey: incognitoKey) }
}
