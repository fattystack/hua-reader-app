# Review guidelines

The Claude reviewer reads this file from the PR's base commit, so a PR can't change its own review rules. A PR that
edits this file is reviewed like any other change. To teach the reviewer something, the way CodeRabbit's learnings
work, add a line here.

## Skip

Leave these out of the review: they're generated, vendored or binary.

- `ReaderCore/Package.resolved`, `App/NovelPluginRuntime/package-lock.json`
- `App/Reader.xcodeproj/**` (XcodeGen writes it from `App/project.yml`)
- `ExternalSources/dexvm-ffi/fixtures/**`, `*.apk`, `*.z`, `*.webp`, `*.png`, `Assets.xcassets/**`
- `Licenses/**`

## Every change

- Swift 6 strict concurrency: no `@unchecked Sendable`, `nonisolated(unsafe)` or `MainActor.assumeIsolated` without a
  comment saying why it's safe. UI state stays on the main actor.
- The app ships empty: no catalogue, no analytics, no ads, no tracking SDKs, no network calls except to servers the
  user added (OPDS, Komga, Kavita, trackers they signed in to, extension and plugin repos they added).
- Logic that doesn't need UIKit or SwiftUI belongs in `ReaderCore`, with a test in `ReaderCore/Tests`.
- New user-facing behaviour gets a line in `README.md` when it changes what the app does.
- Don't flag style, naming or formatting unless it hides a bug.

## By path

- `ReaderCore/**`: must build and pass `swift test` on Linux too, so no Apple-only frameworks (UIKit, SwiftUI,
  CoreData, CryptoKit) without `#if canImport`. Archive and EPUB parsing reads untrusted files: check zip-slip and
  path traversal (`..`, absolute paths, symlinks), size and entry-count limits, and malformed input that could crash.
- `App/Reader/**`: SwiftUI views. Watch for work on the main thread that can block it (file I/O, decoding, network),
  retain cycles in closures and tasks, and state that's lost when a view is recreated.
- `App/Reader/NovelPlugins/**`, `App/NovelPluginRuntime/**`: plugin JavaScript is untrusted. Each plugin runs in its
  own non-persistent `WKWebView` that loads nothing itself. All network goes through the app, http and https only,
  never localhost, link-local or the local network. Flag anything that widens that sandbox, shares cookies between
  plugins, or lets a page reach the app beyond the message bridge.
- `ExternalSources/**`, `App/Reader/External*`: extension code (dexvm running Tachiyomi APKs) is untrusted too. Same
  network rules as plugins. Rust in `dexvm-ffi` must not panic across the FFI boundary.
- `App/Reader/ProStore.swift`, `PaywallView.swift`, `Reader.storekit`: money. Check that purchases are verified, that
  restore works, and that a failed or pending transaction never unlocks Pro.
- Komga, Kavita, OPDS, tracking (`KomgaViews.swift`, `KavitaSession.swift`, `OPDSClient.swift`, `Tracking*`):
  passwords and tokens stay in the Keychain, never in `UserDefaults`, SwiftData, logs or URLs. Plain HTTP is allowed
  only on the local network.
- `App/Reader/Models.swift`, SwiftData and CloudKit: a model change needs a migration path or must be additive and
  CloudKit-compatible (optional or defaulted properties, no unique constraints).
- `App/ReaderUITests/**`, `App/ReaderTests/**`: tests must not depend on the network or on timing (`sleep`).
- `.github/workflows/**`, `.github/claude-review/**`, `scripts/**`: no `pull_request_target`, no widened
  `permissions`, third-party actions pinned to a commit SHA, no secrets or untrusted text (PR titles, bodies, branch
  names, Claude's output) interpolated into `run:` scripts with `${{ }}`, and the merge gate keeps requiring an
  approval that names the head commit. The gate deliberately doesn't wait for CI: the owner wants approved PRs merged
  whatever CI says.
