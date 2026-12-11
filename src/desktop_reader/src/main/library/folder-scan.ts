// Listing the comics in a watched folder: names, sizes and modified times only. No file is opened. Mobile's rules
// (MainActivity.kt): look in every subfolder; skip names that start with a dot and folders called __MACOSX; keep what
// ends .cbz or .cbr, whatever the case; a subfolder that can't be read is skipped, but the folder itself must be readable.
import type { Dirent } from 'node:fs';
import { readdir, stat } from 'node:fs/promises';
import { join } from 'node:path';
import type { FoundFile } from './device-store.ts';
import { comicEnding, isListedName } from './location.ts';

/** How many files are asked about at once: enough to hide a network share's delay, few enough to be gentle on a disk. */
const STAT_AT_ONCE = 16;

/** Tells how many comics have been found so far. */
export type FoundSoFar = (count: number) => void;

/**
 * Every comic in [tree] and below it. Throws if [tree] itself can't be read (it is gone, or the drive isn't there).
 * Never follows a link to a folder, so a loop can't trap it.
 */
export async function listFolder(tree: string, onFound?: FoundSoFar): Promise<FoundFile[]> {
  const found: FoundFile[] = [];
  // The top folder's failure is the caller's to see.
  const top = await readdir(tree, { withFileTypes: true });
  await walk(tree, '', top, found, onFound);
  return found;
}

async function walk(dir: string, path: string, entries: Dirent[], found: FoundFile[], onFound: FoundSoFar | undefined): Promise<void> {
  const files: Dirent[] = [];
  const folders: Dirent[] = [];
  for (const entry of entries) {
    if (!isListedName(entry.name)) continue;
    if (entry.isDirectory()) folders.push(entry);
    else if ((entry.isFile() || entry.isSymbolicLink()) && comicEnding(entry.name)) files.push(entry);
  }
  for (let i = 0; i < files.length; i += STAT_AT_ONCE) {
    const batch = await Promise.all(files.slice(i, i + STAT_AT_ONCE).map((entry) => describe(dir, path, entry)));
    for (const file of batch) if (file) found.push(file);
    onFound?.(found.length);
  }
  for (const folder of folders) {
    const inside = join(dir, folder.name);
    let sub: Dirent[];
    try {
      sub = await readdir(inside, { withFileTypes: true });
    } catch {
      continue;
    }
    await walk(inside, path === '' ? folder.name : `${path}/${folder.name}`, sub, found, onFound);
  }
}

async function describe(dir: string, path: string, entry: Dirent): Promise<FoundFile | null> {
  const location = join(dir, entry.name);
  try {
    const info = await stat(location);
    // A link to a file counts; a link to a folder, or to nothing, does not.
    if (!info.isFile()) return null;
    return { location, name: entry.name, path, size: info.size, modified: Math.floor(info.mtimeMs) };
  } catch {
    return null;
  }
}
