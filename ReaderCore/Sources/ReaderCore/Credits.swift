import Foundation

public struct ProjectCredit: Equatable, Sendable {
    public var name: String
    public var url: String
    public var license: String
    public var note: String

    public init(name: String, url: String, license: String, note: String) {
        self.name = name
        self.url = url
        self.license = license
        self.note = note
    }
}

public struct DependencyCredit: Equatable, Sendable {
    public var name: String
    public var version: String
    public var license: String
    public var url: String
    public var copyright: String

    public init(name: String, version: String, license: String, url: String, copyright: String) {
        self.name = name
        self.version = version
        self.license = license
        self.url = url
        self.copyright = copyright
    }
}

/// Attribution shown on the Credits screen. Keep it in step with CREDITS.md,
/// NOTICE and ReaderCore/Package.resolved. The package tests check that.
public enum Credits {
    public static let noCodeStatement =
        "Reader's design and feature set were inspired by Mihon and Komikku. No code from those " +
        "projects is included: Reader is a separate iOS app, written from scratch. It uses none of " +
        "their source code, assets, names, or logos, and they are not affiliated with it."

    public static let inspirations: [ProjectCredit] = [
        ProjectCredit(
            name: "Mihon",
            url: "https://github.com/mihonapp/mihon",
            license: "Apache-2.0",
            note: "Open-source manga reader for Android."
        ),
        ProjectCredit(
            name: "Komikku",
            url: "https://github.com/komikku-app/komikku",
            license: "Apache-2.0",
            note: "Open-source manga reader for Android, based on Mihon."
        ),
    ]

    /// Swift packages linked into the app. Apple frameworks (SwiftUI, SwiftData,
    /// ImageIO) ship with the system and are not listed here.
    public static let dependencies: [DependencyCredit] = [
        DependencyCredit(
            name: "ZIPFoundation",
            version: "0.9.20",
            license: "MIT",
            url: "https://github.com/weichsel/ZIPFoundation",
            copyright: "Copyright (c) 2017-2025 Thomas Zoechling"
        ),
    ]
}
