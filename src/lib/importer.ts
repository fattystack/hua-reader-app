/**
 * Import comics from the user's own files (Files app / iCloud Drive).
 *
 * - .cbz / .zip  -> one comic per archive, pages extracted one at a time
 * - image files  -> all selected images become one comic, naturally sorted
 *
 * Everything is local; there are no network calls.
 */
import * as DocumentPicker from 'expo-document-picker';
import { File, FileMode } from 'expo-file-system';
import { ImageManipulator, SaveFormat } from 'expo-image-manipulator';

import { listCbzPages } from './cbz';
import { baseName, extensionOf, isArchiveName, isImageName, stripExtension } from './imageFiles';
import { imageSize } from './imageSize';
import { addComic, writeManifest } from './library';
import { naturalCompare } from './naturalSort';
import { comicDir, comicFile } from './paths';
import type { Comic, PageInfo, ReadingMode } from './types';
import { readZipEntry, type ByteSource } from './zip';

export interface ImportProgress {
  title: string;
  done: number;
  total: number;
  item: number;
  itemCount: number;
}

export interface ImportResult {
  imported: Comic[];
  errors: string[];
  canceled: boolean;
}

type Asset = DocumentPicker.DocumentPickerAsset;

const FALLBACK_SIZE = { width: 1000, height: 1500 };

function newId(): string {
  return Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
}

function pageName(index: number, ext: string): string {
  return `p${String(index + 1).padStart(5, '0')}.${ext || 'img'}`;
}

/** Let React paint the progress UI between heavy steps. */
function yieldToUI(): Promise<void> {
  return new Promise((r) => setTimeout(r, 0));
}

/** Very tall, narrow pages => webtoon; otherwise default to manga order. */
export function guessMode(pages: PageInfo[]): ReadingMode {
  if (pages.length === 0) return 'rtl';
  const tall = pages.filter((p) => p.height / p.width > 2.2).length;
  return tall / pages.length > 0.6 ? 'vertical' : 'rtl';
}

async function makeCover(id: string, firstPage: string): Promise<string> {
  try {
    const ctx = ImageManipulator.manipulate(comicFile(id, firstPage).uri);
    ctx.resize({ width: 360 });
    const rendered = await ctx.renderAsync();
    const saved = await rendered.saveAsync({ format: SaveFormat.JPEG, compress: 0.8 });
    const tmp = new File(saved.uri);
    tmp.move(comicFile(id, 'cover.jpg'));
    return 'cover.jpg';
  } catch {
    return firstPage; // fall back to the full-size first page
  }
}

async function finish(
  id: string,
  title: string,
  source: Comic['source'],
  pages: PageInfo[],
): Promise<Comic> {
  await writeManifest(id, pages);
  const cover = await makeCover(id, pages[0].file);
  const comic: Comic = {
    id,
    title,
    pageCount: pages.length,
    cover,
    source,
    addedAt: Date.now(),
    lastReadAt: null,
    lastPage: 0,
    mode: guessMode(pages),
  };
  addComic(comic);
  return comic;
}

async function importArchive(
  asset: Asset,
  onProgress: (done: number, total: number) => void,
): Promise<Comic> {
  const file = new File(asset.uri);
  const handle = file.open(FileMode.ReadOnly);
  const id = newId();
  const dir = comicDir(id);
  try {
    const src: ByteSource = {
      size: handle.size ?? file.size,
      async read(offset, length) {
        handle.offset = offset;
        return handle.readBytes(length);
      },
    };
    const entries = await listCbzPages(src);
    dir.create({ intermediates: true, idempotent: true });
    const pages: PageInfo[] = [];
    for (let i = 0; i < entries.length; i++) {
      const bytes = await readZipEntry(src, entries[i]);
      const name = pageName(i, extensionOf(entries[i].name));
      const out = comicFile(id, name);
      out.create({ overwrite: true });
      await out.write(bytes);
      const size = imageSize(bytes) ?? FALLBACK_SIZE;
      pages.push({ file: name, width: size.width, height: size.height });
      onProgress(i + 1, entries.length);
      if (i % 3 === 0) await yieldToUI();
    }
    return await finish(id, stripExtension(asset.name), 'cbz', pages);
  } catch (e) {
    if (dir.exists) dir.delete();
    throw e;
  } finally {
    handle.close();
  }
}

function titleForImages(names: string[]): string {
  if (names.length === 1) return stripExtension(names[0]);
  let prefix = names[0];
  for (const n of names) {
    while (!n.startsWith(prefix)) prefix = prefix.slice(0, -1);
  }
  prefix = prefix.replace(/[\s_\-.(\[]*\d*$/, '').trim();
  if (prefix.length >= 3) return prefix;
  return `Images ${new Date().toLocaleDateString()}`;
}

async function importImages(
  assets: Asset[],
  onProgress: (done: number, total: number) => void,
): Promise<Comic> {
  const sorted = [...assets].sort((a, b) => naturalCompare(a.name, b.name));
  const id = newId();
  const dir = comicDir(id);
  try {
    dir.create({ intermediates: true, idempotent: true });
    const pages: PageInfo[] = [];
    for (let i = 0; i < sorted.length; i++) {
      const srcFile = new File(sorted[i].uri);
      const bytes = await srcFile.bytes();
      const name = pageName(i, extensionOf(sorted[i].name));
      const out = comicFile(id, name);
      out.create({ overwrite: true });
      await out.write(bytes);
      const size = imageSize(bytes) ?? FALLBACK_SIZE;
      pages.push({ file: name, width: size.width, height: size.height });
      onProgress(i + 1, sorted.length);
      if (i % 3 === 0) await yieldToUI();
    }
    return await finish(id, titleForImages(sorted.map((a) => a.name)), 'images', pages);
  } catch (e) {
    if (dir.exists) dir.delete();
    throw e;
  }
}

function cleanupPickedCopy(asset: Asset) {
  // copyToCacheDirectory made a temporary copy; remove it once imported.
  try {
    const f = new File(asset.uri);
    if (f.exists) f.delete();
  } catch {
    // ignore
  }
}

export async function pickAndImport(onProgress: (p: ImportProgress) => void): Promise<ImportResult> {
  const result = await DocumentPicker.getDocumentAsync({
    // CBZ has no registered iOS type, so allow everything and filter by extension.
    type: '*/*',
    multiple: true,
    copyToCacheDirectory: true,
  });
  if (result.canceled) return { imported: [], errors: [], canceled: true };

  const archives = result.assets.filter((a) => isArchiveName(a.name));
  const images = result.assets.filter((a) => isImageName(a.name));
  const others = result.assets.filter((a) => !isArchiveName(a.name) && !isImageName(a.name));

  const errors: string[] = others.map((a) =>
    extensionOf(a.name) === 'pdf'
      ? `${baseName(a.name)}: PDF isn't supported yet.`
      : extensionOf(a.name) === 'cbr' || extensionOf(a.name) === 'rar'
        ? `${baseName(a.name)}: CBR/RAR isn't supported yet. Convert it to CBZ.`
        : `${baseName(a.name)}: not a CBZ, ZIP or image file.`,
  );
  const imported: Comic[] = [];
  const itemCount = archives.length + (images.length > 0 ? 1 : 0);
  let item = 0;

  for (const a of archives) {
    item++;
    const title = stripExtension(a.name);
    onProgress({ title, done: 0, total: 0, item, itemCount });
    try {
      imported.push(
        await importArchive(a, (done, total) => onProgress({ title, done, total, item, itemCount })),
      );
    } catch (e) {
      errors.push(`${a.name}: ${e instanceof Error ? e.message : String(e)}`);
    } finally {
      cleanupPickedCopy(a);
    }
  }

  if (images.length > 0) {
    item++;
    const title = titleForImages([...images].sort((x, y) => naturalCompare(x.name, y.name)).map((x) => x.name));
    onProgress({ title, done: 0, total: images.length, item, itemCount });
    try {
      imported.push(
        await importImages(images, (done, total) => onProgress({ title, done, total, item, itemCount })),
      );
    } catch (e) {
      errors.push(`Images: ${e instanceof Error ? e.message : String(e)}`);
    } finally {
      images.forEach(cleanupPickedCopy);
    }
  }

  return { imported, errors, canceled: false };
}
