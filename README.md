# Hua Reader

Hua Reader is a native comic and manga reader for iPhone and iPad. It ships empty. You import CBZ, ZIP, and images you already have from the Files app or iCloud Drive. There is no catalogue, no scrapers, and no plugin system. The only network use is the OPDS catalogs you add yourself, and there are no ads or analytics.

The reading mode is remembered for each comic. Until you pick one (or set a fixed default under More → Reader), it is chosen automatically from, in order: a direction the series states itself (Komga's reading direction, or `<Manga>YesAndRightToLeft</Manga>` in a CBZ's ComicInfo.xml), except that a stated left to right or right to left gives way to tall strips; Webtoon when most pages are tall strips; the style its genres and tags name (Manhwa, Manhua, Webtoon or Long Strip scroll as a webtoon, Manga and the Japanese demographics such as Shounen or Seinen read right to left, Comic or Superhero left to right); its language (Japanese reads right to left; Korean scrolls until three pages are in and none is a strip, as Korean sites carry translated manga too); and otherwise right to left for imports and left to right for streamed books. Genres and language come from ComicInfo.xml for imported CBZs, from the series metadata on Komga, and from the source for extension series. For a streamed series, the Reading sheet says under the mode tiles what the mode was picked from (`ReaderCore/ReadingModeDetection.swift`). Novels open in their own text reader, left to right.

## Open and run it on your iPhone

You need Xcode 16 or later (Swift 6, iOS 17 SDK) and a free Apple ID.

1. If `App/Reader.xcodeproj` is not already in the checkout, generate it:

   ```bash
   brew install xcodegen
   xcodegen generate --spec App/project.yml
   ```

   Either way, build the source engine once (needs [rustup](https://rustup.rs); the script adds the iOS Rust targets itself):

   ```bash
   ExternalSources/build-xcframework.sh
   ```

2. Open `App/Reader.xcodeproj` in Xcode.
3. Select the **Reader** target, open **Signing & Capabilities**, and set **Team** to your Personal Team. You only do this once: the next `scripts/update.sh` saves it to `App/Local.xcconfig` (not committed), and every regenerated project reads it from there. You can also write `DEVELOPMENT_TEAM = YOURTEAMID` in that file yourself. If the bundle id `com.fattystack.mangoreader` is already taken, change it to something unique.
4. Connect your iPhone, choose it as the run destination, and press Run.
5. If the phone says the developer is untrusted, open **Settings → General → VPN & Device Management** and trust your certificate.
6. In Reader, open **Browse** and tap **Files** under Manga sources, or tap **Import** when the Library is empty. Pick CBZ, ZIP, or images from Files or iCloud Drive.

The iOS Simulator works the same way. Drag files onto the Simulator, save them in the Files app, then import them.

## Updating after a merge

```bash
scripts/update.sh
```

then press Run. The script pulls, rebuilds the source engine only when something it is built from changed (the dexvm pin, the shim patch, or the FFI sources; usually it is skipped and the whole thing takes seconds), and regenerates `App/Reader.xcodeproj`, keeping your signing team. The Reader target refuses to build with a stale engine ("Engine out of date: run scripts/update.sh").

To make a plain `git pull` enough, run `scripts/install-hooks.sh` once. It installs a `post-merge` hook that does the same work after every merge.

Comics are copied into the app’s documents folder. CBR/RAR and CB7 are not supported yet. PDF pages are rendered to JPEG on import. OPDS 1.2 and 2.0 catalogs work under Browse (plain HTTP is allowed on the local network only). Komga (native API) and Kavita (OPDS plus reader progress sync) servers can be added under Browse.

Pull down on the Library to refresh it: a ring fills as you pull and lets go into the refresh, and a pill under the bar counts the series as they are asked ("Updating 4 of 12 series", for the automatic refresh too), then how many new chapters the Updates check found on your servers (tap it, when there are some, to open Updates). The watched folder is checked for new files, each Komga, Kavita and OPDS series in the Library is asked of its server (a series the server answers 404 for, while the server itself answers, leaves the Library; one that was read stays in History), and then every Library series is checked for new chapters: server chapter counts, the Updates check, extension series and plugin novels. The same refresh runs by itself while the app is open: on opening it and every 15 minutes after, waiting while a reader is open (More → Advanced → Refresh library automatically). Series pages from Komga, Kavita, OPDS catalogs, extensions and novel plugins also refresh on a pull.

## Moving from Mihon, Tachiyomi or LNReader

**More → Backup & restore → Create backup** saves straight to a Backups folder with no file picker: **iCloud Drive › Reader › Backups** in builds signed for iCloud when the device uses iCloud Drive, otherwise **On My iPhone › Reader › Backups** (On My iPad on iPad). Each file is named for the day (`Reader 2026-11-05.huabk`), and a second backup that day gets a number instead of replacing the first. The alert that follows has **Show in Files**. **Restore backup** still opens the file picker, so a backup from anywhere can be restored, including one from before the renames that ends in `.mangobk` or `.mrbackup`.

**More → Backup & restore → Import from Mihon or Tachiyomi** reads a Mihon backup (`.tachibk`) or an older Tachiyomi one (`.proto.gz`); forks that write the same format (TachiyomiSY, J2K and others) work too. Each library series whose extension is installed here goes into the Library as a series from that extension, with the chapters marked read, the chapter read last (and its page) for Continue and History, and its category: Reader keeps one category per series, so a series in several goes into the first by the backup's order, and categories are matched by name or made. Series outside the library that have reading history are kept for History. No chapters or pages are downloaded (only the extensions it installs, below) and nothing is overwritten: a series already here only gains read chapters, and takes the backup's last read chapter only when it is newer. Before adding series, the import offers the backup's extension repositories, as a restore does, then installs the extensions its library series need that aren't installed: each extension repository added here is read again, and a package that lists the backup's source (by the id the index gives, else the id worked out from the source's name and language, else a name only one listed source has) is installed as its Install button would, then the series are matched again. Series whose extension no repository lists, or whose install failed, are counted by source name in the summary; add a repository that lists them and import again (importing twice adds nothing twice). Mihon names a source by an id made from its name, language and version, so the id is worked out again for each installed source (`ReaderCore/MihonBackup.swift`); a source that sets its own id matches only when its name is unique among installed sources and the id is not that name's in another language. Tracking, bookmarks, preferences and source settings are not imported.

The same section has two more buttons for novels. **Import from LNReader** reads the `.zip` LNReader saves under More › Backup (2.0 and 2.1 backups). Reader and LNReader run the same plugins, so each library novel whose plugin is installed here goes into the Library as a novel from that plugin, with the chapter read last (by its read time) and how far into it, for Continue and History, and its category, matched by name or made; a novel in several categories goes into the first by LNReader's order, and LNReader's Default and Local are not categories here. Novels outside the library that were read are kept for History. As with Mihon, no chapters are downloaded and nothing is overwritten, a novel already here takes the backup's place only when it was read more recently, and plugins its library novels need that aren't installed are installed first from the novel plugin repositories added here (each list is read again; a plugin is found by its id), as their Install buttons would. Novels whose plugin no repository lists, or whose install failed, are counted by plugin name so it can be added and the backup imported again. Novels LNReader imported from files are left out, and so are settings, downloaded chapters and covers LNReader saved on its device. **Export for LNReader** saves `Reader for LNReader 2026-11-07.zip` beside the backups: every novel from a plugin in the Library or History, with the chapter list saved on this device (or none, and LNReader fetches it when it updates its library), the chapters before the current one marked read, the current one with its place and read time, and the Library categories, plus one named for the export (`From Reader 2026-11-07 14:05:09`) that holds every library novel: LNReader's category names are unique, and 2.1.3 and earlier leave a novel in no tab when its category's name is already taken there. Import from LNReader passes over these categories, so a novel that makes the trip back keeps only its own. Only the library section is written, so LNReader 2.1 or later restores it without asking for settings, plugins or downloaded files, and then names the plugins it needs. LNReader 2.1.3 and earlier restore rows by their ids, deleting whatever is already under them, so the export's ids start from the time it was made, far above LNReader's own: restoring it adds to the library LNReader has, and a novel LNReader already has stays as it is there (newer LNReader updates it). EPUBs stay in Reader. Both directions are in `ReaderCore/LNReaderBackup.swift`.

## Light novels

- **EPUB novels**: EPUB files import from Files, the watched folder, Komga and Kavita, and open in a text reader (ten themes, the last five LNReader's reader presets, plus page and text colours of your own that Customize saves as themes, as LNReader's Theme settings do; three fonts, size, spacing, pages (the default: tap or swipe to turn; the previous and next chapters each get a page of their own before and after the text, centred cards as in the manga reader, and turning past one opens that chapter) or scroll (the text moves only under the finger; a tap anywhere shows the controls), chapter list, time left). The chrome matches the manga reader: the top bar, a pill with the page slider between the chapter arrows, and a Reading sheet with page turn, brightness, Theme & Colors (a tile per theme showing Aa in its colours, and Customize, which swaps the sheet for a preview, Background and Text colour pickers, and Save as theme or Delete theme), font, size, spacing, keep screen on and the chapter buttons; the same settings are under More > Reader > Light novels. Pages are CSS columns on the root element, one per screen, so the web view scrolls sideways a page at a time. Novels open without the zoom transition, whose sideways-swipe dismissal would fight the page turns. The Library splits into Manga and Novels, picked from a dropdown that hangs from the title (the app's own card, not a system menu, with how many series each side holds): each side has its own grid, category counts, search and Continue card, and the Library opens on the side last picked. Parsing lives in `ReaderCore` (`EPUB.swift`, `Novel.swift`); the reader serves chapters straight out of the archive under a private URL scheme, so nothing from a book is written to disk as a path. Progress is a chapter plus a fraction of it. The tracking sheet opened from a novel searches AniList for the NOVEL format and lists MyAnimeList light novels first. Not done yet: Komga and Kavita progress sync for EPUBs (the Komga request body builder is in `KomgaAPI.progressionBody`), imported fonts, and text-to-speech.
- **Novel sources**: Extensions accepts an LNReader-format plugin list (`plugins.min.json`). Its plugins install like extensions, list under Novel sources in Browse, and open novels in the same text reader; novels can be added to the Library and resume where you stopped. A novel's page opens from the copy saved on the device (Application Support for Library novels, Caches otherwise, covers included), and its plugin is asked again only on a pull, from Updates, or once that copy is 12 hours old. Chapters download from the series page (per chapter, or Next chapter / Next 5 / Next 10 / All unread / All) into Application Support/NovelDownloads, one file per chapter under hashed names, with the chapter list kept beside them so downloaded chapters open offline; ⋯ > Remove downloads deletes them. While reading, the next two chapters and the previous one are fetched ahead, and the reading position is saved once scrolling settles, at most every 30 seconds inside a chapter (each save redraws the novel's page under the reader, which lists every chapter), and at once on a chapter change, on closing and on leaving the app. Plugins are JavaScript. Each runs alone in its own hidden, non-persistent `WKWebView` (`NovelPlugins/NovelPluginRuntime.swift`, at most four open at once) whose page may not load anything itself: all network access goes through the app (`URLSession`, http and https only, never this device or the local network), with a cookie jar of the plugin's own. The runtime and the libraries plugins expect (cheerio, htmlparser2, dayjs, @noble/ciphers, protobufjs) are bundled from `App/NovelPluginRuntime` (`npm ci && npm run build`, `npm test`). Not done yet: global search, plugin settings, sites behind Cloudflare checks, and tracking for plugin novels.

## Tests

Platform-independent logic (archive reading, natural sort, page lists, the reading-mode heuristic, categories, and sorting) lives in the `ReaderCore` Swift package. ZIPFoundation reads the archives.

```bash
swift test --package-path ReaderCore
```

That command is meant to pass on Linux and on macOS.

## Continuous integration

`.github/workflows/ci.yml` runs on push, and on pull requests from this repository whose author is an owner, member, or collaborator. Fork pull requests do not run it. The job uses `runs-on: [self-hosted, manga-reader]`, the same labels as the Claude review workflow, so it is picked up by `Erics-MacBook-Pro-manga-reader` and does not use a paid GitHub-hosted runner.

1. Choose the newest Xcode installed under `/Applications`.
2. `swift test --package-path ReaderCore`
3. Install XcodeGen only when `xcodegen` is not already on the machine, then `xcodegen generate --spec App/project.yml`
4. `xcodebuild build` and `xcodebuild test` for an available iPhone simulator, with code signing disabled

Swift Package Manager downloads are cached. A newer run on the same ref cancels the older one.

Claude review is a separate workflow (`.github/workflows/claude-review.yml`) that reviews pull requests the way CodeRabbit does and merges them as soon as it approves, whatever CI says (label a PR `hold` to keep it open; taking the label off merges it). It does not build the app. Each PR gets a walkthrough comment (summary, changes by file, a sequence diagram, review effort, related PRs, pre-merge checks) and a review with inline comments, committable suggestions and prompts for AI agents. Later pushes are reviewed incrementally, and threads the new commits fix are resolved. Mention `@claude` in a comment, or reply to one of its review comments, to ask it something (`.github/workflows/claude-chat.yml`). `@claude help` lists the commands: `review`, `full review`, `resolve`, `pause`, `resume`. Review rules by path live in `.github/claude-review/guidelines.md`. It runs shellcheck, actionlint, swiftlint and gitleaks on the changed files when the review runner has them (`brew install shellcheck actionlint swiftlint gitleaks`).

## iCloud sync (needs a paid Apple Developer account)

The models are CloudKit-compatible. The store syncs only in builds made with `READER_ICLOUD = YES` in `App/Local.xcconfig`, which adds the iCloud entitlement and turns on `CloudSync.isBuiltIn` (`App/Reader/CloudSync.swift`). UI tests and the unit-test host keep sync and iCloud Drive backups off and use their own store file (see "Testing iCloud backups" in the doc linked below). It also needs the **iCloud sync** switch in More > Backup & restore. In every other build the switch shows as "iCloud sync (Unavailable)", off and greyed out, and a free Personal Team still signs the app. The same entitlement gives Create backup its iCloud Drive folder. It is not ready to ship yet. [docs/icloud-sync.md](docs/icloud-sync.md) has the setup steps, a map of what syncs and what does not, the known gaps, and the plan.

Synced: library records, categories, reading progress, bookmarks. Not synced: comic files (they stay on each device) and server passwords (Keychain).
