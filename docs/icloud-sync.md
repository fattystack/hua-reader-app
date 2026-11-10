# iCloud sync

The plan for syncing Reader across a person's devices with iCloud: what syncs now, what does not, what breaks, and the order to fix it in.

## Status

The plumbing is in place and is off in every build unless you switch it on (see "Turning it on" below). The SwiftData models are CloudKit-compatible: every attribute has a default, the one relationship is optional with an inverse, and nothing uses `@Attribute(.unique)`. With the build switch on and **More > Backup & restore > iCloud sync** set, the main store mirrors to the private CloudKit database `iCloud.com.fattystack.mangoreader`.

It is **not ready to ship**. The gaps below would show up as broken rows and duplicates on a second device.

## Turning it on

This needs a paid Apple Developer team. A free Personal Team cannot sign the iCloud entitlement.

1. Use the paid team for the **Reader** target. `scripts/update.sh` saves it to `App/Local.xcconfig`.
2. In the [developer portal](https://developer.apple.com/account/resources/identifiers/list/cloudContainer), create the iCloud container `iCloud.com.fattystack.mangoreader`. Xcode's automatic signing can also create it the first time it signs with the entitlement.
3. Add one line to `App/Local.xcconfig`:

   ```
   READER_ICLOUD = YES
   ```

   This line attaches `App/Reader/Reader.entitlements` (CloudKit, iCloud Documents for the backup folder, and push for silent change notifications) and defines `ICLOUD_SYNC`, which turns `CloudSync.isBuiltIn` on. `App/Signing.xcconfig` holds the wiring.
4. Run `scripts/update.sh` (or `xcodegen generate --spec App/project.yml`), then build to a device signed into iCloud.
5. Turn on **More > Backup & restore > iCloud sync** and relaunch. The toggle takes effect on the next launch.
6. Before the first App Store build, open the [CloudKit Console](https://icloud.developer.apple.com/) and deploy the Development schema to Production. After that the schema can only grow. See "Schema rules".

If the CloudKit store fails to open (a missing entitlement, a container the team does not own, a schema CloudKit rejects), the app opens the same store file without CloudKit and the iCloud footer says why (`CloudSync.startFailure`). Before this change it fell back to an empty in-memory library.

Without the build switch the row still shows as **iCloud sync (Unavailable)**, off and greyed out, with a footer that says sync isn't available in this version. A runtime switch can't add an entitlement, so the switch alone can't turn sync on. UI test launches show the same row in every build (see "Testing iCloud backups").

The same entitlement gives Create backup a folder in iCloud Drive: **iCloud Drive › Reader › Backups** (`BackupFolder.swift`, with `NSUbiquitousContainers` in `Info.plist`). It does not need the iCloud sync switch. Without iCloud, or when the device is signed out of iCloud Drive, backups go to **On My iPhone › Reader › Backups**. The Reader folder can take a build or two to appear in iCloud Drive after the container is first added; raising `CURRENT_PROJECT_VERSION` helps.

## Testing iCloud backups

Backups to iCloud Drive need the same build switch as sync (steps 1 to 4 above), and nothing else: you can leave **iCloud sync** off.

1. On a device signed in to iCloud with iCloud Drive on, open **More > Backup & restore** and tap **Create backup**. The alert should say **iCloud Drive › Reader › Backups**, and **Show in Files** should open that folder. If it says "iCloud Drive couldn’t take it", the reason follows; a container the team does not own is the usual one.
2. On a second device (or after deleting and reinstalling the app), tap **Restore backup** and pick the file from iCloud Drive › Reader › Backups. The file does not need to be downloaded first: restore reads it through `NSFileCoordinator` (`BackupFolder.read`), which downloads it. Mihon and LNReader imports read the same way.
3. Turn iCloud Drive off for Reader (Settings › your name › iCloud › iCloud Drive) and create a backup again. It should go to **On My iPhone › Reader › Backups**.

Tests never touch iCloud, whatever the build: under a UI test launch (`-UITest…` arguments) or the app hosting the unit tests, `CloudSync.isAvailable` and `CloudSync.backupsUseICloud` are false. Those launches also open their own store file (`Application Support/TestStore`), never the real one: UI-test seeding deletes the library, and deletes made in the real file while CloudKit was off would still be exported the next time the app opens it with sync on. Test runs also don't fill iCloud Drive with backups. The one exception is `BackupTests.testCreateBackupSavesToICloudDrive`, which launches with `-UITestICloudBackup` to save one real backup to iCloud Drive. It skips on a build or device without iCloud.

Background modes include `remote-notification` in every build, so CloudKit's silent pushes can wake the app to import changes. Without the `aps-environment` entitlement nothing is delivered, and the mode does nothing.

## Data map

Each row is one kind of user data, where it lives, and what happens to it with sync on.

### SwiftData, synced store (`ReaderApp.openStore`)

| Model | What it holds | With sync on | Gap |
|---|---|---|---|
| `ComicRecord` | Imported or downloaded comics and novels: title, progress (`lastPage`, `lastProgression`, `lastReadAt`), bookmarks, reading mode, category, On Hold | Syncs | **Files do not sync.** On another device the row appears with no cover, and opening it fails (`ReaderView.load` sets `failed`). The record also does not say where it came from: `sourceRaw` is the file format, and `seriesName` is the feed title only. So the other device cannot download the file again. |
| `CategoryRecord` | Library categories | Syncs | Two devices that each create "Reading" end up with two categories. CloudKit cannot enforce uniqueness. |
| `SavedSeries` | Server and extension series in the Library, streamed-chapter History, extension read logs (`readChapterIDs`, `chapterPagesData`) | Syncs | **Duplicates.** `SavedSeries.find` and `recordRead` insert when nothing matches, so two devices reading the same series before they sync create two rows. An extension series cannot open on a device that does not have the extension installed. |
| `ServerRecord` | OPDS, Komga and Kavita servers: name, address, username | Syncs | **The password does not sync.** It is in the Keychain with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (`OPDSClient.swift`), so the server arrives on the other device without it. |
| `UpdateRecord` | Rows on the Updates page | Syncs | Each device's background check inserts the same chapter, which gives duplicate rows. `ChapterAlerts.record` dedupes against what is already local, not against what is about to arrive. Notifications fire on every device. |
| `ExternalRepoRecord` | Extension and novel-plugin repositories, with the trusted signing key | Syncs | The installed packages stay on one device, so the other device lists the repository but no sources. This is acceptable, and the user installs what they want. The trusted fingerprint travels with the repository, which is the user's own decision syncing. |

### SwiftData, local-only store (`"LocalOnly"`)

| Model | Why it never syncs |
|---|---|
| `InstalledExtensionRecord` | Describes an APK on this device |
| `InstalledNovelPluginRecord` | Describes a script on this device |

### UserDefaults (never syncs today)

| Data | Keys | Should it sync? |
|---|---|---|
| Per-series reader settings: mode, scale, background, crop | `ReaderSessionSettings.keyPrefix…`, `readingMode:<scope>` | Yes. A setting chosen for a series should follow the series. |
| Bookmarks on streamed chapters | `remoteBookmarks.<chapterID>` | Yes. `ComicRecord.bookmarks` already syncs, so bookmarks behave differently depending on where the chapter came from. |
| AniList and MyAnimeList series links, pending progress | `<service>.links`, `<service>.pending` | Links yes. Pending progress no, because each device should send its own. |
| App preferences: appearance, Library sort, grid and filters, haptics, brightness, title languages, pinned and hidden Browse sources, novel reader settings | `appearance`, `librarySort`, `libraryGrid`, `titleLanguages`, `browse.*`, … | Optional. `NSUbiquitousKeyValueStore` fits these: few, small, fixed keys. |
| Device-only state: watched folder, chapter-alert watch list and timestamps, onboarding seen, incognito, the external-sources notice, and Show adult sources | `watchedFolder*`, `chapterWatch`, `*CheckedAt`, `hasSeenOnboarding`, `incognitoMode`, `externalSources*` | No |

### Keychain (this device only)

| Data | Should it sync? |
|---|---|
| Server passwords and Kavita API keys | Probably, through iCloud Keychain (`kSecAttrSynchronizable`). This is a user-visible privacy choice, so it is a decision for the owner. |
| AniList and MAL tokens | Probably not. Signing in again on each device is normal and keeps refresh-token races away. |

### Files (never synced)

These are comic pages, covers and manifests (`Documents/Library/<id>`), EPUBs, downloaded novel chapters, extension APKs, novel-plugin scripts, and the offline cache.

## Risks to fix before shipping

In order of how badly they show up:

1. **Rows with no files on the other device.** This is the biggest visible problem. See decision 1.
2. **Deletes reach every device, but files do not.** Deleting a comic on the iPhone removes the record on the iPad, and the iPad's `Documents/Library/<id>` folder stays behind with no record. This needs an orphan sweep after a remote change. The reverse rule matters just as much: never delete a record because its files are missing here, or one device would wipe the library on all of them.
3. **Duplicates** of `CategoryRecord`, `SavedSeries` and `UpdateRecord`, plus `ComicRecord`s for the same file imported on two devices (each import makes a new UUID). This needs one dedupe pass, run at launch and on `NSPersistentStoreRemoteChange`. It merges by natural key (category name; server and series id; update key), keeps the oldest row, takes the newest `lastReadAt` progress, and moves relationships over before it deletes.
4. **Stale progress overwrites new progress.** `ReaderView.load` saves `lastPage` and `lastReadAt = .now` on open. If the iPad has not imported the iPhone's later page yet, opening the comic on the iPad stamps the old page as the newest. CloudKit resolves conflicts by last writer wins, so the older position wins. A fix: write the open only when the page changes, or keep the furthest page when both devices moved recently.
5. **Servers with no password** on the second device. Each needs a "Sign in" state rather than failing requests.
6. **Turning sync on with two populated devices** uploads both libraries. This is the same case as risk 3, but large. Run the dedupe before the first export, if possible, or straight after the first import.

## Schema rules once Production is deployed

- Add properties, never rename, remove, or change their type. A rename is a remove plus an add, and it loses the data.
- Every new property needs a default or must be optional. The current models already follow this ("Defaulted so stores migrate").
- No `@Attribute(.unique)`, and no non-optional relationships.
- A new model must be added to the `synced` list in `ReaderApp.openStore`, or to the local-only configuration if it describes files on this device.
- Exercise every model once in a Development build so the record types exist before the schema is deployed.

## Plan

**Phase 0 (this change).** One build switch (`READER_ICLOUD`), the entitlements, the push background mode, the fallback that keeps the on-disk library, and this map.

**Phase 1: make the synced store correct.** This needs the paid team so it can be tested on two devices.
- Dedupe pass (risk 3), with ReaderCore unit tests for the merge rules.
- Orphan-file sweep (risk 2).
- Progress writes that cannot move backwards (risk 4).
- Library rows for records without files on this device, following decision 1.
- Record the origin of downloaded chapters (server id and chapter id) on `ComicRecord`, so another device can download them again.
- Servers without a password show "Sign in".

**Phase 2: move per-series state into synced data.** Move streamed bookmarks, per-series reader settings and tracker links into the synced store, as fields on `SavedSeries` or `ComicRecord` or as a small new model. `NSUbiquitousKeyValueStore` is limited to 1,024 keys, and a large library has more series than that, so it does not fit here. App preferences can go to `NSUbiquitousKeyValueStore` if wanted.

**Phase 3: polish.** A sync status line ("Last synced …"), handling for an iCloud account change (`CKAccountChanged`), and whatever decisions 1 and 2 add.

## Decisions for the owner

1. **Comic files on other devices.**
   - (a) *Metadata only.* Rows without files show a cloud badge. Server and extension chapters download again on tap, and hand imports say "Import this file on this device". **Recommended for the first release:** it uses no iCloud storage and needs no file-sync machinery.
   - (b) *Files in iCloud Drive* (the app's ubiquity container). Everything follows the user, but large libraries fill iCloud quotas, and the app has to handle evicted and still-downloading files.
   - (c) *Hide* rows whose files are not on this device. Simplest, but then sync only carries progress.
2. **Server passwords through iCloud Keychain?** It is convenient. It also means a password leaves the device, which today's code deliberately prevents.
