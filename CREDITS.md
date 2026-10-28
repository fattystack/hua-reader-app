# Credits

## Inspiration

Reader's design and feature set were inspired by two open-source Android manga
readers:

| Project | Repository | License |
| --- | --- | --- |
| Mihon | https://github.com/mihonapp/mihon | Apache License 2.0 |
| Komikku | https://github.com/komikku-app/komikku | Apache License 2.0 |

Both projects are licensed under the Apache License, Version 2.0
(https://www.apache.org/licenses/LICENSE-2.0). Their `LICENSE` files are the
unmodified Apache-2.0 text. Neither repository has a `NOTICE` file (checked
2026-10-25 on Mihon's `main` branch and Komikku's `master` branch). Their READMEs
state these copyright lines:

- Mihon: "Copyright © 2015 Javier Tomás" and "Copyright © 2024 Mihon Open Source Project"
- Komikku: "Copyright 2015 Javier Tomás"

**No code from those projects is included.** Mihon and Komikku are written in
Kotlin for Android. Reader is a separate SwiftUI app for iOS, written from
scratch. We looked at how those apps work and are laid out, and we use none of
their source code, assets, names, or logos. Mihon and Komikku are not affiliated
with Reader and do not endorse it.

## Open-source dependencies

Reader links one third-party Swift package. Apple frameworks that ship with
iOS (SwiftUI, SwiftData, ImageIO, UIKit) are not third-party dependencies.
The license below was read from ZIPFoundation's `LICENSE` file.

### Runtime

| Package | Version | License | Copyright |
| --- | --- | --- | --- |
| ZIPFoundation | 0.9.20 | MIT | Copyright (c) 2017-2025 Thomas Zoechling |

https://github.com/weichsel/ZIPFoundation

The MIT license text is in `Licenses/ZIPFoundation-LICENSE.txt`.

XcodeGen is a development tool used to generate the Xcode project. It is not
linked into the app.

The in-app Credits screen (More → Credits) shows the same information. The
data lives in `ReaderCore/Sources/ReaderCore/Credits.swift`.
`ReaderCore/Tests/ReaderCoreTests/CreditsTests.swift` checks it against
`Package.swift`, `Package.resolved`, and the dependency's license file.

### Spike only: dexvm (F19 external sources, do not merge)

The `external-sources-spike` branch statically links dexvm, a Rust DEX
interpreter, to run Mihon/Keiyoushi extension APKs.

| Library | Version | License | Copyright |
| --- | --- | --- | --- |
| dexvm | 0.2.1 (git 38d3438) | Apache-2.0 | none stated in the repository (no NOTICE file) |

https://github.com/tachibana-shin/dexvm

The unmodified license text is in `Licenses/dexvm-LICENSE.txt`. dexvm pulls in
about 200 Rust crates (rquickjs, zip, dom_query and others); their licenses are
not yet collected. Do that before shipping. The in-app Credits screen does not
list dexvm yet.
