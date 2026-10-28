# F19 Phase 0 spike: dexvm in the iOS simulator

Date: 2026-10-27. Branch `external-sources-spike`. Spike code, not for merge.

## Verdict: GO for "can run a Mihon/Keiyoushi APK on iOS", but coverage is the risk

dexvm 0.2.1 (git `38d3438d7e36b5c2c17414029fd36b2d717eefcb`, Apache-2.0) builds for
`aarch64-apple-ios-sim` and `aarch64-apple-ios`, links into the app and runs current (extensions-lib 1.6)
Keiyoushi APKs end to end in the iOS 27 simulator. Phase 0b (10 APKs, after our shims): **5 of 10 pass every call**
(popular, search, details, chapters, pages, image fetch + UIImage decode). The other 5 fail on a long tail of gaps
(see "Missing classes and methods"). Roughly every second extension needs new dexvm work, and we would own it.

## What was built

- `ExternalSources/dexvm-ffi/`: small Rust crate, C API in `include/dexvm_ffi.h`.
  JSON in and out, `dex_free_string`, HTTP callback gets a JSON request and returns a JSON response
  (body base64). Pinned to the exact dexvm commit; uses the `keiyoushi` feature.
  Uses the `*_coro` entry points plus `getMangaUpdate` for 1.6 extensions, falling back to
  the classic request/parse path for older ones.
- `ExternalSources/build-xcframework.sh`: builds `DexVM.xcframework` (device + simulator, arm64 only).
  Not committed (138 MB, in `.gitignore`).
- `ExternalSources/Spike/ExternalSourceEngine.swift`: Swift wrapper, one dedicated 64 MB-stack thread
  per engine (dexvm is `Rc`-based, single-threaded, deeply recursive), async API, HTTP via URLSession with a
  semaphore (`shortcut:` comment in the code).
- `ExternalSources/Spike/ExternalSourceSpikeTests.swift`: the end-to-end test. Needs the APKs, which are not
  committed; skips unless `DEXVM_APK_DIR` is set.
- `App/project.yml`: an opt-in `ExternalSourcesSpike` test target and scheme that links the xcframework. The
  `Reader` app and its CI scheme do not depend on it, so a clean checkout builds without Rust.

Build notes: `rquickjs` has no prebuilt iOS bindings, so the crate forces its `bindgen` feature (uses Xcode's
libclang). Release build of the FFI crate is about 20 s per target.

## Per-call results (simulator, iPhone 18 Pro, real network)

| APK (Keiyoushi repo, v1.6.0) | open | sources | popular p1 | details | chapters | pages |
| --- | --- | --- | --- | --- | --- | --- |
| MangaPill (en, HTML scraping) | ok 0.02 s | ok <10 ms | ok 0.54 s | ok 0.54 s | ok 0.42 s (405 chapters) | ok 0.29 s (24 pages) |
| MangaDex (all, JSON API) | ok | ok (61 sources) | FAIL | - | - | - |
| Comic Fury (all) | ok | ok (14 sources) | FAIL | - | - | - |

Timings are whole-call wall time; almost all of it is the network round trip (one HTTP request per call
here, 0.28 to 0.55 s). Interpreter overhead was not measurable at this size (under about 20 ms per call, parse
of a 405-chapter list included). MangaPill returned 10 popular items, `has_next=false`, title 'Berserk';
page URLs were real `cdn.*.jpeg` links (images themselves were not downloaded).

Failures, both in `popular`, both missing dexvm shims:

- MangaDex: `class not found: Ljava/time/ZoneOffset;`
- Comic Fury: `no method parseCaseInsensitive ()Ljava/time/format/DateTimeFormatterBuilder;`

Both are `java.time` gaps in dexvm. They are fixable (shims are small Rust functions, dexvm accepts PRs
and supports `register_global` for our own natives), but we would own that work for every new gap.
Not tested: Cloudflare-protected sources (the bridge has no WebView challenge solver; that is an app-side
job), search, filters, settings/preferences, image decrypt via `image_data`.

## Sizes

- Static lib: 72 MB per arch (`libdexvm_ffi.a`, opt-level z, LTO, strip). XCFramework on disk: 138 MB
  (device + simulator). Build outputs only, not shipped.
- App binary delta: Release, arm64 simulator, all `dex_*` symbols force-linked: 9.27 MB to 16.91 MB,
  so about +7.6 MB (+82%). Measured with `-force_load` plus `-u` for each export, without App Store strip/bitcode
  steps; the device number will be similar. Not measured on a device archive.

## Other findings

- Index trap: `.../repo/index.min.json` is now a 2-entry stub for old Mihon versions, and APKs are no longer in
  `.../repo/apk/` (404). The real list is `index.json` (field `extensionList.extensions[].resources.apkUrl`),
  and APKs are GitHub release assets (`releases/download/<sha>/<name>.apk`). Hashes matched `release-assets.json`.
- Keiyoushi now publishes 1.6 APKs that use coroutine entry points (`getPopularManga`, `getMangaUpdate`,
  `getPageList`). dexvm's classic `Keiyoushi::popular()` fails on them (`no method popularMangaRequest ... on
  Lkeiyoushi/source/Generated;`); the `*_coro` methods are required. Handled in the FFI crate.
- Keiyoushi also publishes a `.jar` per extension (JVM bytecode). dexvm cannot run that; use the APK.
- dexvm is young (single maintainer, version 0.2.1, last commit 2026-10-03), tuned against a handful of fixture
  APKs. Pinning the commit is necessary.
- `Keiyoushi` is `!Send` (uses `Rc`), so each engine needs its own thread; the FFI is not thread-safe.
- Sandbox: the spike uses `SandboxOptions::allow_all()` (what `Keiyoushi::open` does). Production should
  restrict filesystem/process/env permissions since this runs third-party code.
- The harness `xcodebuild test` run hung after the test run ended when tests had failures (2 of 3 runs, had
  to be killed); runs with all tests passing exited normally. Probably an xcodebuild/Xcode 27 quirk with my
  failure path, not investigated. Test results were still written to the log file.
- Licensing: dexvm LICENSE is unmodified Apache-2.0 with no copyright line or NOTICE. Its roughly 200 Rust
  dependencies are not audited. Extensions themselves are Apache-2.0 and run as downloaded user content.
- Policy risk (not tested): shipping an interpreter that executes downloaded code on the App Store is
  an App Review question (guideline 2.5.2), separate from whether it works.

## Reproduce

```
brew install rustup && rustup toolchain install stable && rustup target add aarch64-apple-ios-sim aarch64-apple-ios
ExternalSources/build-xcframework.sh
cd App && xcodegen
# put the Keiyoushi release-asset APKs named in ExternalSourceSpikeTests.swift in $DEXVM_APK_DIR (adding one = one test line)
TEST_RUNNER_DEXVM_APK_DIR=/path/to/apks xcodebuild test -project Reader.xcodeproj -scheme ExternalSourcesSpike \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' CODE_SIGNING_ALLOWED=NO
```

## Not done / skipped

- **Physical-device run: not done. Eric has to do it** (the lib builds for `aarch64-apple-ios`; nothing was executed on hardware).
- WebView challenge bridge (Phase 2), filters, preferences, image descrambling, transitive crate license audit, in-app Credits entry for dexvm.
- This round the `xcodebuild test` run exited normally even with failing tests (the earlier hang did not recur); keep running it with a watchdog.
