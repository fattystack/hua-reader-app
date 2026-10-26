/**
 * CBZ = a ZIP of page images. This module picks out the pages and puts them
 * in reading order (natural sort on the full path, so sub-folders like
 * "Chapter 2/" come before "Chapter 10/").
 */
import { isPageEntry } from './imageFiles';
import { naturalCompare } from './naturalSort';
import { readZipDirectory, type ByteSource, type ZipEntry } from './zip';

export function orderPageEntries(entries: readonly ZipEntry[]): ZipEntry[] {
  return entries.filter((e) => isPageEntry(e.name)).sort((a, b) => naturalCompare(a.name, b.name));
}

export async function listCbzPages(src: ByteSource): Promise<ZipEntry[]> {
  const pages = orderPageEntries(await readZipDirectory(src));
  if (pages.length === 0) throw new Error('No images found in this archive.');
  return pages;
}
