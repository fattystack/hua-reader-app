# Reader

A minimal, dark comic/manga reader for iPhone and iPad, built with React Native + Expo
(SDK 58, TypeScript, expo-router). It runs in **Expo Go**: no custom native code.

Reader ships with **no content** and has no catalogue, sources, scrapers or plugins. It only
opens files you already have, picked from the Files app / iCloud Drive. It makes no network
calls and has no ads or analytics.

## What it does

- **Import** with the "Add" button (multi-select is supported):
  - `.cbz` / `.zip` archives: one comic per archive. Pages are extracted one at a time with a
    pure-JS ZIP reader (store + deflate, ZIP64), sorted naturally (`2.jpg` before `10.jpg`,
    sub-folders kept in order). `__MACOSX`, dotfiles and non-images are skipped.
  - Loose images (jpg, png, webp, gif, bmp, avif, heic): all selected images become one comic,
    sorted naturally by file name.
  - PDF and CBR/RAR aren't supported yet; they're skipped with a message.
- **Library**: a grid of covers with title, page count and progress (New / 42% / Finished).
  Long-press a comic to mark it unread or delete it.
- **Reader**:
  - Three modes: **Left → Right** (comics), **Right → Left** (manga), **Vertical** (webtoon).
    Switch from the reader controls. The mode is saved per comic. New imports default to
    Right → Left, or Vertical if most pages are tall strips.
  - Paged modes: swipe, or tap the left/right third of the screen to turn the page. Tap the
    middle to show controls. Pinch or double-tap to zoom (iOS).
  - Page indicator, page slider for jumping, and it opens at your last page.
  - Performance: expo-image, windowed lists (only nearby pages are mounted), and the next
    pages are preloaded.

Everything is stored in the app's Documents folder (`library/<id>/` holds the page files, a
cover thumbnail and `manifest.json`). The library index and reading progress are kept in
AsyncStorage.

## Run it on your iPhone with Expo Go

1. Install **Expo Go** from the App Store.
2. On a computer with Node.js **22.13+**:
   ```bash
   npm install
   npx expo start
   ```
3. Scan the QR code with the iPhone Camera app and it opens in Expo Go.
   Your phone and computer need to be on the same Wi-Fi.

**Not on the same network** (or running on a remote machine)? Use a tunnel:

```bash
npx expo start --tunnel ngrok    # works without an Expo account (needs @expo/ngrok; the CLI offers to install it)
# or
npx expo start --tunnel          # SDK 58 default "expo" tunnel; requires `npx expo login`
```

To get comics onto the phone, save `.cbz` files or images in the Files app (or iCloud Drive),
then tap **Add** in Reader.

## Development

```bash
npm run typecheck      # tsc --noEmit
npm run lint           # expo lint
npm test               # unit tests for ZIP/CBZ parsing, natural sort, image sizes
npx expo-doctor
npx expo export --platform ios
```

Project layout:

```
src/app/_layout.tsx        root stack, dark theme, saves on background
src/app/index.tsx          library grid + import
src/app/reader/[id].tsx    reader screen
src/components/            PagedReader, ZoomablePage, VerticalReader, ReaderOverlay, ...
src/lib/zip.ts             random-access ZIP reader (fflate for inflate)
src/lib/cbz.ts             page filtering + natural ordering
src/lib/importer.ts        document picker -> files on disk
src/lib/library.ts         library store (AsyncStorage) + manifests
test/cbz.test.ts           node:test unit tests (run with tsx)
```

## Known limitations

- No PDF, CBR/RAR or CB7 yet (they need native code or a large WASM decoder).
- Zoom is iOS only and isn't available in Vertical mode yet.
- Very tall single images (long webtoon strips) are shown at full height and can be heavy on memory.
- The web build renders the UI but can't import, because expo-file-system isn't available on web.
