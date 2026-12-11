// Where a comic file is, and which files count as comics. A location is an absolute path in the file's own
// real case, so two ways of writing the same path on Windows come out as one string.
import { realpath } from 'node:fs';
import { basename, extname, resolve, sep } from 'node:path';
import { promisify } from 'node:util';

// The disk's own spelling of a path (the real case on Windows); the plain fs/promises one doesn't give it.
const realPath = promisify(realpath.native);

/** The ending of a comic file the library lists, lower case. */
export type ComicEnding = '.cbz' | '.cbr';

/** Whether [name] is a comic the library lists: `.cbz` or `.cbr`, whatever the case. */
export function comicEnding(name: string): ComicEnding | null {
  const ending = extname(name).toLowerCase();
  return ending === '.cbz' || ending === '.cbr' ? ending : null;
}

/** Whether the library should look inside a folder of this name (mobile's rule: not hidden, not a Mac leftover). */
export function isListedName(name: string): boolean {
  return !name.startsWith('.') && name !== '__MACOSX';
}

/** [path] as an absolute path in the real case the disk keeps for it, or as resolved if the disk can't say. */
export async function canonicalPath(path: string): Promise<string> {
  const absolute = resolve(path);
  try {
    return await realPath(absolute);
  } catch {
    return absolute;
  }
}

/** The form two paths are compared in: Windows paths ignore case, and a trailing separator is not part of a name. */
export function comparable(path: string, platform: string = process.platform): string {
  let plain = resolve(path);
  if (plain.length > 1 && plain.endsWith(sep)) plain = plain.slice(0, -1);
  return platform === 'win32' ? plain.toLowerCase() : plain;
}

/** Whether [a] and [b] name the same place. */
export function samePath(a: string, b: string, platform: string = process.platform): boolean {
  return comparable(a, platform) === comparable(b, platform);
}

/** Whether [inner] is [outer] or inside it. */
export function isInside(outer: string, inner: string, platform: string = process.platform): boolean {
  const o = comparable(outer, platform);
  const i = comparable(inner, platform);
  if (i === o) return true;
  return i.startsWith(o.endsWith(sep) ? o : o + sep);
}

/** A folder's name for a list: its last name, or the whole path for a drive root. */
export function folderLabel(path: string): string {
  return basename(path) || path;
}
