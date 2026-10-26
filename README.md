# Reader

Reader is a native comic and manga reader for iPhone and iPad. It ships empty. You import CBZ, ZIP, and images you already have from the Files app or iCloud Drive. There is no catalogue, no scrapers, and no plugin system. This version does not use the network, and it has no ads or analytics.

New imports default to right-to-left, or vertical when most pages are tall strips. The reading mode is remembered for each comic.

## Open and run it on your iPhone

You need Xcode 16 or later (Swift 6, iOS 17 SDK) and a free Apple ID.

1. If `App/Reader.xcodeproj` is not already in the checkout, generate it:

   ```bash
   brew install xcodegen
   xcodegen generate --spec App/project.yml
   ```

2. Open `App/Reader.xcodeproj` in Xcode.
3. Select the **Reader** target, open **Signing & Capabilities**, and set **Team** to your Personal Team. If the bundle id `com.fattystack.reader` is already taken, change it to something unique.
4. Connect your iPhone, choose it as the run destination, and press Run.
5. If the phone says the developer is untrusted, open **Settings → General → VPN & Device Management** and trust your certificate.
6. In Reader, open **Library** or **Browse** and tap **Import**. Pick CBZ, ZIP, or images from Files or iCloud Drive.

The iOS Simulator works the same way. Drag files onto the Simulator, save them in the Files app, then import them.

Comics are copied into the app’s documents folder. PDF, CBR/RAR, and CB7 are not supported yet. OPDS, Komga, and Kavita are listed under Browse as coming soon and are not implemented.

## Tests

Platform-independent logic (archive reading, natural sort, page lists, the reading-mode heuristic, categories, and sorting) lives in the `ReaderCore` Swift package. ZIPFoundation reads the archives.

```bash
swift test --package-path ReaderCore
```

That command is meant to pass on Linux and on macOS.

## Continuous integration

`.github/workflows/ci.yml` runs on pull requests, on `macos-latest`:

1. `swift test --package-path ReaderCore`
2. `xcodegen generate` (if you are looking at a checkout that already contains `App/Reader.xcodeproj`, CI generates it again from `App/project.yml`)
3. `xcodebuild build` and `xcodebuild test` for an available iPhone simulator, with code signing disabled

Swift Package Manager downloads are cached. A newer run on the same branch cancels the older one.

The separate Claude review workflow is unchanged. It reviews pull requests and can merge them after approval. It does not build the app.
