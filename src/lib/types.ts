export type ReadingMode = 'ltr' | 'rtl' | 'vertical';

export const READING_MODES: { mode: ReadingMode; label: string; hint: string }[] = [
  { mode: 'ltr', label: 'Left → Right', hint: 'Comics' },
  { mode: 'rtl', label: 'Right → Left', hint: 'Manga' },
  { mode: 'vertical', label: 'Vertical', hint: 'Webtoon' },
];

export interface PageInfo {
  /** File name inside the comic's folder (relative, so it survives app-container moves). */
  file: string;
  width: number;
  height: number;
}

export interface Comic {
  id: string;
  title: string;
  pageCount: number;
  /** Relative file name of the cover thumbnail inside the comic folder. */
  cover: string;
  source: 'cbz' | 'images';
  addedAt: number;
  lastReadAt: number | null;
  /** Zero-based index of the last page viewed. */
  lastPage: number;
  mode: ReadingMode;
}

export function progressPercent(c: Pick<Comic, 'lastPage' | 'pageCount' | 'lastReadAt'>): number {
  if (c.lastReadAt == null || c.pageCount <= 0) return 0;
  return Math.round(((c.lastPage + 1) / c.pageCount) * 100);
}
