import { Directory, File, Paths } from 'expo-file-system';

/**
 * Everything lives under <Documents>/library/<comicId>/.
 * We only ever persist ids and relative file names; absolute URIs are rebuilt
 * at runtime because iOS can move the app container between launches/updates.
 */
export function libraryDir(): Directory {
  return new Directory(Paths.document, 'library');
}

export function comicDir(id: string): Directory {
  return new Directory(Paths.document, 'library', id);
}

export function comicFile(id: string, name: string): File {
  return new File(Paths.document, 'library', id, name);
}

export function comicFileUri(id: string, name: string): string {
  return comicFile(id, name).uri;
}
