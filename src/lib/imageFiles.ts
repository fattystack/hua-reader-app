/** Helpers for recognising page images by file name. */

export const IMAGE_EXTENSIONS = ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'avif', 'heic', 'heif'];
export const ARCHIVE_EXTENSIONS = ['cbz', 'zip'];

export function extensionOf(name: string): string {
  const base = name.split('/').pop() ?? name;
  const dot = base.lastIndexOf('.');
  return dot > 0 ? base.slice(dot + 1).toLowerCase() : '';
}

export function baseName(path: string): string {
  return path.split('/').pop() ?? path;
}

export function stripExtension(name: string): string {
  const dot = name.lastIndexOf('.');
  return dot > 0 ? name.slice(0, dot) : name;
}

export function isImageName(name: string): boolean {
  return IMAGE_EXTENSIONS.includes(extensionOf(name));
}

export function isArchiveName(name: string): boolean {
  return ARCHIVE_EXTENSIONS.includes(extensionOf(name));
}

/**
 * True for archive entries that are page images we should show:
 * skips folders, macOS resource forks (__MACOSX/, ._foo.jpg) and hidden files.
 */
export function isPageEntry(path: string): boolean {
  if (path.endsWith('/')) return false;
  const parts = path.split('/');
  if (parts.some((p) => p === '__MACOSX')) return false;
  const base = parts[parts.length - 1];
  if (base.startsWith('.')) return false;
  return isImageName(base);
}
