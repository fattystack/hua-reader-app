# Manga Reader for iOS — Design Doc (MVP)

Owner: Eric Qiu · Author: SaaS CEO · Status: v1, Oct 25, 2026
Working name: **[App name]** (final name is Eric's call)

The official editable copy is the Google Doc: https://docs.google.com/document/d/16C4KukKTOVPcVw3jZsZBOTdrOs8f5KWh61UfTNuNVpY/edit
This repo copy mirrors it for engineering.

## 1. Goal
Ship a native iPhone/iPad manga and comic reader with Mihon-level features and real Apple polish, then charge for a Pro tier. The MVP is "done" when every item in section 4 meets its acceptance check, the app is on TestFlight, and it is ready for App Store submission.

## 2. Users and problems
- **Self-hosters** (Komga, Kavita, OPDS servers): iOS clients feel clunky, progress sync breaks, and offline reading is weak.
- **Collectors with their own files** (CBZ/CBR/ZIP/PDF in Files or iCloud): they want a fast, beautiful library that never loses their place.
- **Ex-Mihon/Android users and frustrated Tachimanga users**: they want Mihon's power without ads, crashes, or a non-native UI.

## 3. Product principles
1. **Native first.** SwiftUI, SF Symbols, system sheets, haptics, Dynamic Type, dark mode, and an iPad sidebar. No Material look.
2. **Bring your own content.** The app ships empty. It reads local files, iCloud, OPDS, Komga and Kavita only. It has no scrapers or extension system, and it never suggests or lists servers.
3. **Never lose progress.** Reading position is saved on every page turn and can be backed up and restored.
4. **No ads, ever.** Money comes from Pro.
5. **Private by default.** No tracking SDKs. Logins live in the Keychain.

## 4. MVP scope (must-haves with acceptance checks)
| # | Feature | Status | Done when |
|---|---------|--------|-----------|
| 1 | **Import local files** (CBZ, ZIP, PDF, image folders) via Files, Share sheet, and drag and drop on iPad. PDF uses PDFKit. CBR is not in this row. | In progress | Opening a CBZ, ZIP, PDF, or image folder adds it to the Library with a cover. PDF pages are rendered with PDFKit. Corrupt or oversized files show a clear error and are never half-imported. CBR is not required. |
| 2 | **iCloud Drive / Files folders** as a watched source | Not started | A user picks a folder once, and new files there appear in the Library automatically. |
| 3 | **Reader** with left-to-right, right-to-left, vertical, and webtoon (continuous scroll) modes, plus a per-series default | In progress | Each page opens in under 300 ms on an iPhone 12. Pinch and double-tap zoom work, scrolling holds 60 fps, the next 3 pages are preloaded, and the mode is remembered per series. |
| 4 | **Reader controls**: tap zones, page slider, brightness, background colour, keep-screen-on, and spreads on iPad | In progress | All controls are reachable in one tap from the reader overlay. |
| 5 | **Library**: grid or list view, categories, sort and filter (unread, downloaded, source), search, and badges showing unread counts | In progress | A library of 1,000 series scrolls smoothly and search returns results instantly. |
| 6 | **OPDS 1.2/2.0 catalogs** (covers Kavita and most servers) | In progress | A user can add a catalog URL with optional basic auth, browse, search, open, and download from it. |
| 7 | **Komga** native API | In progress | A user can browse libraries and series, read with page streaming, and reading progress syncs both ways with the server. |
| 8 | **Kavita** native API (progress sync) | In progress | Progress syncs both ways with the server. Browsing can use OPDS. |
| 9 | **Offline downloads** with a queue | Not started | Users can download a chapter, a range, or all unread. Downloads keep going in the background and can be paused or resumed, and storage use is shown per series. |
| 10 | **History and Updates tabs** | In progress | History shows recently read chapters with a resume button. Updates lists new chapters found on connected servers. |
| 11 | **Backups** | Not started | A user can export to a single `.mrbackup` (JSON plus covers) file in Files and restore it on a fresh install with progress intact. |
| 12 | **Pro tier** (StoreKit 2) | Not started | The paywall, 7-day trial, restore purchases, and gating described in section 7 all work in the sandbox. |
| 13 | **iCloud sync (Pro)** | Not started | Library, categories, and progress sync between an iPhone and an iPad within about a minute. |
| 14 | **New-chapter alerts (Pro)** | Not started | A background refresh checks servers, and a local notification arrives when a followed series has a new chapter. |
| 15 | **Settings and credits** | In progress | Settings covers reader defaults, storage, backups, and about. The credits screen shows the Mihon/Komikku Apache-2.0 notices. |
| 16 | **Onboarding** | Not started | A first launch explains in three screens how to add content (files, folders, or a server), with no suggested sources. |

Status is what the `swift-app` code does, not whether the "Done when" check has been measured. **Done** would mean that row is in the app. **In progress** means part of the row is in the app, or the work is on another branch. **Not started** means this tree does not have it. Rows 6–8 are in progress on branch `week2-servers`. On `swift-app`, Browse only lists OPDS, Komga, and Kavita as "Coming soon."

## 5. Out of scope for MVP
Web scrapers and extensions, Android, CBR/RAR (v1.1, because RAR extraction libraries have licensing restrictions), social features and comments, translation and OCR, a content store, tracker sync (AniList/MAL; candidate for v1.1), a Mac app (an iPad build may run on Apple Silicon Macs), and custom themes beyond light, dark, and true black.

## 6. UX and information architecture
- **Tabs (iPhone)**: Library · Updates · History · Browse (sources) · Settings. On iPad, the tabs become a sidebar.
- **Series detail**: cover hero, metadata, a Continue button, a chapter list with read and downloaded state, and swipe actions to mark read or download.
- **Reader**: full-bleed and immersive. A tap shows a frosted overlay with the title, slider, mode, and settings sheet.
- **Style**: large titles, system materials, SF Symbols, spring animations, haptics on page snaps and actions. Full support for Dynamic Type and VoiceOver labels.

## 7. Monetization
| | Free | Pro ($1.99/mo · $14.99/yr · $24.99 lifetime, 7-day trial) |
|---|---|---|
| Reading, all modes, local files and iCloud folders | ✅ | ✅ |
| Offline downloads, backups (manual) | ✅ | ✅ |
| Server connections (OPDS/Komga/Kavita) | 1 | Unlimited |
| iCloud sync across devices | — | ✅ |
| New-chapter alerts | — | ✅ |
| Automatic scheduled backups | — | ✅ |
| Alternate app icons | — | ✅ |
Founder offer (pending Eric): 50% off lifetime for the first 100 signups.

## 8. Architecture
- **Platform**: iOS/iPadOS 17+, Swift 5.10+, SwiftUI, and the Observation framework.
- **Modules** (Swift Package in the repo):
  - `ReaderCore`: archive and page decoding (ZIPFoundation for CBZ/ZIP, ImageIO for images including WebP), page cache, and prefetch. PDF is in the MVP and is rendered with PDFKit in the app target, because PDFKit is not available to the Linux package tests. CBR/RAR is v1.1 and is not part of this module.
  - `Library`: a SwiftData model store, with CloudKit mirroring enabled only for Pro.
  - `Sources`: a `ContentSource` protocol (`browse`, `search`, `series`, `chapters`, `pages`, `reportProgress`) with `LocalSource`, `FolderSource`, `OPDSSource`, `KomgaSource`, and `KavitaSource` implementations, using URLSession async/await.
  - `Downloads`: a background URLSession queue that writes to Application Support, with a per-series storage index.
  - `Sync & Backup`: `.mrbackup` export and import, plus a progress reconciler where the newest page wins, per chapter.
  - `Notifications`: BGAppRefreshTask checks followed series and posts a UNUserNotification.
  - `Store`: StoreKit 2 entitlements, cached locally, behind one `isPro` gate.
- **Data model**: `Series(id, sourceID, remoteID, title, cover, categories, readingMode)`, `Chapter(id, seriesID, number, title, pageCount, downloaded)`, `Progress(chapterID, page, updatedAt, completed)`, `Source(id, kind, baseURL, keychainRef)`, `Category`, `HistoryEntry`.
- **Security**: credentials are stored in the Keychain only, connections must use HTTPS (HTTP requires an explicit opt-in for LAN servers), there are no analytics SDKs, and archives are checked for size and path traversal (zip-slip) on import.

## 9. Quality bar
- Unit tests for ReaderCore, every source parser (using recorded fixtures), the progress reconciler, and backup round-trips.
- UI tests for import, read, resume, and the purchase flow (sandbox).
- CI: the Claude review on every PR, plus an Xcode build and tests on Eric's self-hosted Mac runner, limited to same-repo PRs from the owner or collaborators.
- Performance targets: cold launch under 1 s, chapter open under 500 ms locally, no dropped frames in webtoon mode, and memory under 300 MB on a 200-page chapter.

## 10. Legal and App Store
- Apache-2.0 credits for Mihon/Komikku live in `CREDITS.md`, `NOTICE`, and the in-app Credits screen. Mihon's name is not used in marketing headlines.
- An empty reader with user-supplied sources is allowed on the App Store. To reduce rejection risk under guideline 5.2 (intellectual property), the app shows no sample or pirated content, ships no default sources, and the review notes explain that users bring their own servers.
- An IP lawyer consult is recommended before charging (Eric's call).

## 11. Build sequence (continuous, small PRs)
1. Merge the core app (PR #4) and the reviewer/CI safety fix.
2. Sources: Files and iCloud folders, then OPDS, then Komga, then Kavita.
3. Downloads queue, then backups.
4. Reader polish and the Apple-style restyle pass across all screens, plus onboarding.
5. History and Updates, plus background refresh.
6. StoreKit Pro, iCloud sync, and alerts.
7. Hardening: performance, accessibility, crash-free testing, App Store assets and review notes, then TestFlight.
Target: MVP feature-complete about 3 weeks from now, with TestFlight right after (this needs the $99 Apple Developer account, which requires Eric's OK).

## 12. Go-to-market (SaaS Growth)
### Who it's for
1. Self-hosters with Komga or Kavita servers who read on iPhone/iPad.
2. Mihon users who moved to iPhone and miss it.
3. iPad comic and manga readers with their own CBZ/ZIP files.

### Positioning
"Powerful manga reading, with the polish of a real iPhone app. No ads. Ever."
- vs Tachimanga: no ads, native SwiftUI (not Flutter), reliable downloads and progress.
- vs Panels: manga-first (right-to-left, webtoon), Komga/Kavita/OPDS built in.
- Mihon and Komikku are credited in the footer and CREDITS.md only, never in the name or headline.
- Ships empty; no scrapers or pirate sources, which keeps it safe for the App Store and subreddits.

### Pricing (MVP)
- Free: unlimited reading, all reader modes, no ads.
- Pro: $1.99/month, $14.99/year, or $24.99 lifetime, with a 7-day trial. Pro covers iCloud sync (more later).
- Founder offer: the first 100 waitlist signups get 50% off lifetime ($12.49). Needs Eric's OK.
- Comparison: Panels $1.49/mo, $14.99/yr, $19.99 once; Tachimanga $1.99/mo, $9.99/yr, $24.99-29.99 lifetime.

### Launch plan
1. Waitlist page (draft ready) goes live after Eric's OK, once there's an app name and email storage.
2. Discussion post on r/mihon or r/ios now, for feedback plus waitlist signups.
3. Komga/Kavita Discord and Reddit posts once server connections are actually in the build.
4. 20 TestFlight testers by Nov 15 (needs the $99 Apple Developer account, Eric's call).
5. Build in public on X with short screen recordings of the reader.
6. App Store launch, then Product Hunt and r/iosapps.

### First 100 users target
Komga/Kavita 40, Mihon-on-iPhone 30, iPad comic readers 20, X 10.

### Numbers to track weekly
Waitlist signups (by source), TestFlight testers who open the app 2+ times, Pro trial starts, Pro conversion, churn after launch.


## 13. Open decisions (Eric)
1. App name.
2. Founder offer: yes or no (50% off lifetime for the first 100).
3. When to buy the $99 Apple Developer account (needed for TestFlight).
4. IP lawyer consult before charging: yes or no.
5. Go on publishing the waitlist page.

## Recorded decisions
- **PDF is in the MVP**, built with Apple's PDFKit. **CBR is v1.1, post-MVP**, because RAR extraction libraries have licensing restrictions. The `swift-app` importer still rejects both.

## Appendix. Code on `swift-app`

Sections 4 and 8 are the plan. This appendix is only the code on `swift-app`. There is no `Sources`, `Downloads`, `Sync`, `Notifications`, or `Store` module yet, and the app does not talk to the network or the Keychain.

### Modules

**ReaderCore** (`ReaderCore/`) is a Swift 6 package for iOS 17 and macOS 14. It has no UIKit, so `swift test` can run on Linux. The only dependency is ZIPFoundation 0.9.20 (MIT), pinned to that version. It contains:

- `ComicArchive` reads CBZ and ZIP. It does not read RAR or PDF. PDF is in the MVP and will be rendered with PDFKit in the app target (PDFKit is not available to the Linux package tests). CBR stays out until v1.1.
- `PageList` decides which files are pages, what to name them on disk, and which imports are archives, images, or unsupported.
- `NaturalSort` orders page names so `page2` comes before `page10`.
- `ImageHeader` reads pixel size from PNG, GIF, BMP, WebP, and JPEG headers without decoding the bitmap. HEIC and AVIF return nil.
- `ReadingMode`, `StoredPage`, `ComicManifest`, and `ReadingProgress`.
- `LibraryOrganizer` filters by category, sorts, searches titles, and lists recently read comics.
- `Credits` is the Mihon, Komikku, and ZIPFoundation text shown in the app.

**App** (`App/project.yml`) is the SwiftUI application. Bundle id `com.fattystack.reader`, display name Reader, iOS 17, Swift 6 with strict concurrency, iPhone and iPad, no Mac Catalyst. XcodeGen generates the Xcode project; it is not committed. The app owns the screens, SwiftData, the importer, and ImageIO decoding. Image decoding is not in ReaderCore, because ImageIO is not part of the Linux test build.

### SwiftData

One store holds two models. If that store cannot open, the app uses an in-memory store instead.

**CategoryRecord:** `id` (UUID), `name` (String), `createdAt` (Date), `comics` (list of `ComicRecord`). Deleting a category nullifies the comic's category. The comic stays in the library.

**ComicRecord:** `id` (UUID), `title` (String), `pageCount` (Int), `coverFileName` (String), `sourceRaw` (String, `cbz` or `images`), `addedAt` (Date), `lastReadAt` (Date, optional), `lastPage` (Int), `modeRaw` (String, `ltr`, `rtl`, or `vertical`), `category` (optional `CategoryRecord`).

There is no Series, Chapter, Progress, Source, or HistoryEntry model. History is `lastReadAt` and `lastPage` on the comic. Appearance, page-turn haptics, library sort, and the category filter are `AppStorage`, not SwiftData.

### Import pipeline

1. Library or Browse opens the system file picker and can take many files, including files that live in iCloud Drive. Separately, opening a CBZ or ZIP from another app calls `onOpenURL`. The declared document types are CBZ and ZIP only. There is no folder bookmark, no drag and drop, and no watcher.
2. The URL is security-scoped before the copy starts.
3. Each file is copied into a temporary inbox under a UUID name. The extension is kept only so the app can tell a CBZ from a PDF.
4. Each CBZ or ZIP becomes one comic. Loose images in the same batch become one comic, in natural order. PDF, CBR/RAR, and CB7 stop with an error and are not written into the library. That is the code today. PDF import with PDFKit is still to be built. CBR is deferred to v1.1.
5. For an archive, `ComicArchive` reads the central directory, keeps image entries, and skips directories, `__MACOSX`, dotfiles, and non-images. A page whose declared uncompressed size is over 200 MiB, or an archive whose pages sum to over 2 GiB, is rejected. Each entry is streamed to a URL the app chose. The entry path is never joined onto a directory, so a name like `../../secret.jpg` cannot escape. Symlink entries are refused.
6. Pages land in `Documents/Library/<uuid>/` as `p00001.jpg` and so on (five-digit index plus the original extension). The file name is rejected if it contains a slash. `manifest.json` is version 1 and lists each page file with its pixel size. `cover.jpg` is a 720-pixel JPEG of the first page, or the first page file itself if that thumbnail cannot be written. If neither the header parser nor ImageIO can read a size, the page is stored as 1000×1500 so the import still finishes.
7. New comics default to right-to-left, or to vertical when more than 60% of pages are taller than 2.2 times their width. Vertical is the webtoon mode. There is no fourth mode, and the choice is stored on the comic, not on a series. A `ComicRecord` is inserted only after the folder is complete. A failed comic deletes its folder. The temp inbox is always removed. A file that iOS copied into `Documents/Inbox` is deleted only after at least one comic from that open succeeds.

```mermaid
flowchart TD
  pick["Files picker or Open In"] --> scope["Security-scoped URL"]
  scope --> stage["Copy into a temp inbox"]
  stage --> split{"Kind"}
  split -->|CBZ or ZIP| list["List images from the ZIP central directory"]
  list --> limit["Stop if a page is over 200 MiB or the archive is over 2 GiB"]
  limit --> extract["Stream each page to Documents/Library/uuid/p#####.ext"]
  split -->|Loose images| images["One comic, natural sort"]
  split -->|PDF, CBR, CB7, other| reject["Error, nothing kept"]
  extract --> finish["manifest.json, cover.jpg, ComicRecord"]
  images --> finish
```

The reader then loads pages with ImageIO, capped to the screen and to 8192 pixels. An in-memory cache holds 24 images. Opening a comic preloads the next two pages and the previous one. Paged mode pinch-zooms to 4× and double-taps to 2.5×. Vertical mode does not zoom.
