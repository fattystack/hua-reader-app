import Foundation

public struct ProjectCredit: Equatable, Sendable {
    public var name: String
    public var url: String
    public var license: String
    public var note: String
    public var copyright: [String]

    public init(name: String, url: String, license: String, note: String, copyright: [String] = []) {
        self.name = name
        self.url = url
        self.license = license
        self.note = note
        self.copyright = copyright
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

    /// Neither upstream repository ships a NOTICE file; the copyright lines come from their READMEs.
    public static let apacheNotice =
        "Licensed under the Apache License, Version 2.0 (the \"License\"); you may not use these works " +
        "except in compliance with the License. You may obtain a copy of the License at " +
        "https://www.apache.org/licenses/LICENSE-2.0. Unless required by applicable law or agreed to in " +
        "writing, software distributed under the License is distributed on an \"AS IS\" BASIS, WITHOUT " +
        "WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied."

    public static let inspirations: [ProjectCredit] = [
        ProjectCredit(
            name: "Mihon",
            url: "https://github.com/mihonapp/mihon",
            license: "Apache-2.0",
            note: "Open-source manga reader for Android.",
            copyright: ["Copyright © 2015 Javier Tomás", "Copyright © 2024 Mihon Open Source Project"]
        ),
        ProjectCredit(
            name: "Komikku",
            url: "https://github.com/komikku-app/komikku",
            license: "Apache-2.0",
            note: "Open-source manga reader for Android, based on Mihon.",
            copyright: ["Copyright 2015 Javier Tomás"]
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

    /// Native code linked into the app (DexVM.xcframework), built from source. dexvm's LICENSE has no copyright line
    /// and the repository has no NOTICE file (checked at the pinned commit).
    public static let nativeLibraries: [DependencyCredit] = [
        DependencyCredit(
            name: "dexvm",
            version: "0.2.1 (38d3438)",
            license: "Apache-2.0",
            url: "https://github.com/tachibana-shin/dexvm",
            copyright: "Runs external sources. Unmodified Apache-2.0 license, no copyright line."
        ),
    ]
}
