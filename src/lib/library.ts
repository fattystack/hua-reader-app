/**
 * Library state: a tiny observable store persisted to AsyncStorage.
 * Page manifests (one entry per page) live in each comic's folder as JSON so
 * the AsyncStorage blob stays small.
 */
import AsyncStorage from '@react-native-async-storage/async-storage';
import { useSyncExternalStore } from 'react';

import { comicDir, comicFile } from './paths';
import type { Comic, PageInfo, ReadingMode } from './types';

const STORAGE_KEY = 'reader.library.v1';

type State = { loaded: boolean; comics: Comic[] };

let state: State = { loaded: false, comics: [] };
const listeners = new Set<() => void>();
let saveTimer: ReturnType<typeof setTimeout> | null = null;

function emit() {
  for (const l of listeners) l();
}

function setComics(comics: Comic[], persist = true) {
  state = { loaded: true, comics };
  emit();
  if (persist) scheduleSave();
}

function scheduleSave() {
  if (saveTimer) clearTimeout(saveTimer);
  saveTimer = setTimeout(() => {
    saveTimer = null;
    void flush();
  }, 400);
}

export async function flush(): Promise<void> {
  if (saveTimer) {
    clearTimeout(saveTimer);
    saveTimer = null;
  }
  await AsyncStorage.setItem(STORAGE_KEY, JSON.stringify(state.comics));
}

let loading: Promise<void> | null = null;
export function loadLibrary(): Promise<void> {
  if (!loading) {
    loading = (async () => {
      try {
        const raw = await AsyncStorage.getItem(STORAGE_KEY);
        const comics: Comic[] = raw ? JSON.parse(raw) : [];
        // Drop entries whose files were removed (e.g. app data partially cleared).
        setComics(comics.filter((c) => comicDir(c.id).exists), false);
      } catch {
        setComics([], false);
      }
    })();
  }
  return loading;
}

function subscribe(l: () => void) {
  listeners.add(l);
  return () => listeners.delete(l);
}

export function useLibrary(): State {
  return useSyncExternalStore(subscribe, () => state, () => state);
}

export function useComic(id: string | undefined): Comic | undefined {
  const s = useLibrary();
  return s.comics.find((c) => c.id === id);
}

export function getComic(id: string): Comic | undefined {
  return state.comics.find((c) => c.id === id);
}

export function addComic(c: Comic) {
  setComics([c, ...state.comics]);
}

function update(id: string, patch: Partial<Comic>) {
  setComics(state.comics.map((c) => (c.id === id ? { ...c, ...patch } : c)));
}

export function saveProgress(id: string, lastPage: number) {
  const c = getComic(id);
  if (!c) return;
  if (c.lastPage === lastPage && c.lastReadAt != null && Date.now() - c.lastReadAt < 5000) return;
  update(id, { lastPage, lastReadAt: Date.now() });
}

export function setMode(id: string, mode: ReadingMode) {
  update(id, { mode });
}

export function markUnread(id: string) {
  update(id, { lastPage: 0, lastReadAt: null });
}

export function removeComic(id: string) {
  try {
    const dir = comicDir(id);
    if (dir.exists) dir.delete();
  } catch {
    // ignore: entry is removed from the library either way
  }
  setComics(state.comics.filter((c) => c.id !== id));
}

export async function writeManifest(id: string, pages: PageInfo[]) {
  const f = comicFile(id, 'manifest.json');
  f.create({ overwrite: true });
  await f.write(JSON.stringify({ version: 1, pages }));
}

export async function readManifest(id: string): Promise<PageInfo[]> {
  const f = comicFile(id, 'manifest.json');
  const json = JSON.parse(await f.text());
  return json.pages as PageInfo[];
}
