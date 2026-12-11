// The comics on this PC as one list: those in watched folders and those opened on their own, each with the place saved
// for it and what was read from it. Ported from local_files.dart, less the downloads (the desktop app has none) and the
// server's answers, which v2.12 Item 7 adds: until then a comic that can be read is `notChecked`.
import { basename } from 'node:path';
import type { LocalFile, UnreadableNotice } from '../../shared/types.ts';
import { titleOfFile, whereIsFile } from '../pages/comic-info.ts';
import type { AddedFolder, DeviceComic, FileDetails, FoundFile, OpenedFile } from './device-store.ts';
import { comicEnding, comparable } from './location.ts';
import { wordingFor } from './unreadable.ts';
import type { Unreadable } from './unreadable.ts';

/** One comic to list, from wherever it came. */
export interface Entry {
  location: string;
  name: string;
  /** The watched folder it is in, if any. */
  folder: string | null;
  path: string;
  /** What the folder's listing says, where it does (an opened file's are only known once it is read). */
  size: number | null;
  modified: number | null;
  opened: boolean;
}

/** What is known about the comics, looked up one at a time so a single card can be made as cheaply as all of them. */
export interface Lookups {
  details(location: string): FileDetails | null;
  comic(fingerprint: string): DeviceComic | null;
  unreadable(location: string): Unreadable | undefined;
  missing(location: string): boolean;
}

/** Every comic to list. A folder that can't be reached has its files left out; a file opened on its own that a folder also lists shows once, as the folder's. */
export function gatherEntries(
  opened: readonly OpenedFile[],
  inFolders: readonly { tree: string; file: FoundFile }[],
  folders: readonly AddedFolder[],
  isReachable: (tree: string) => boolean,
): Entry[] {
  const watched = new Set(folders.filter((f) => isReachable(f.tree)).map((f) => f.tree));
  const entries: Entry[] = [];
  const covered = new Set<string>();
  for (const { tree, file } of inFolders) {
    if (!watched.has(tree)) continue;
    covered.add(comparable(file.location));
    entries.push({ location: file.location, name: file.name, folder: tree, path: file.path, size: file.size > 0 ? file.size : null, modified: file.modified, opened: false });
  }
  for (const file of opened) {
    if (covered.has(comparable(file.location))) continue;
    entries.push({ location: file.location, name: file.name, folder: null, path: '', size: null, modified: null, opened: true });
  }
  return entries;
}

/** The details that belong to the file as the folder last listed it, or null: a replaced file is read again. */
export function currentDetails(entry: Entry, saved: FileDetails | null): FileDetails | null {
  if (!saved) return null;
  if (entry.modified === null) return saved;
  return saved.stamp === entry.modified && (entry.size === null || saved.size === entry.size) ? saved : null;
}

const noticeOf = (reason: Unreadable): UnreadableNotice => {
  const { short, sentence, hint } = wordingFor(reason);
  return { short, sentence, hint: hint ?? null };
};

/** A comic as the page shows it. [coverUrl] says where the picture for a fingerprint is served from. */
export function buildCard(entry: Entry, lookups: Lookups, coverUrl: (fingerprint: string) => string): LocalFile {
  const details = currentDetails(entry, lookups.details(entry.location));
  const verdict = details ? undefined : lookups.unreadable(entry.location);
  // A file that has gone is missing even if it was read once: its saved details stay for its place, not to say it is there.
  const missing = lookups.missing(entry.location);
  const isCbr = comicEnding(entry.name) === '.cbr';
  // A .cbr is only known to be readable once it has been read (some are zips); a .cbz is taken as readable until it says otherwise.
  const supported = missing ? false : details ? true : !verdict && !isCbr;
  const comic = details?.fingerprint ? lookups.comic(details.fingerprint) : null;
  const checking = !details && !verdict && !missing;
  return {
    location: entry.location,
    title: titleOfFile(entry.name),
    fileName: entry.name || basename(entry.location),
    where: whereIsFile(entry.location),
    // Nothing is known of a file that can't be read, and nothing is asked of the server about it.
    status: details && !missing ? 'notChecked' : null,
    folder: entry.folder,
    path: entry.path,
    opened: entry.opened,
    size: entry.size ?? details?.size ?? null,
    pageCount: details?.pageCount ?? comic?.pageCount ?? null,
    cover: details?.fingerprint && details.coverPath ? coverUrl(details.fingerprint) : null,
    fingerprint: details?.fingerprint ?? null,
    currentPage: comic?.currentPage ?? 0,
    readState: comic?.status ?? 'unread',
    lastReadAt: comic?.lastReadAt ?? null,
    supported,
    checking,
    missing,
    unreadable: verdict ? noticeOf(verdict) : null,
  };
}

/** Recently read first, newest first; the never read follow, by title. */
export function byLastRead(a: LocalFile, b: LocalFile): number {
  if (a.lastReadAt && b.lastReadAt) return a.lastReadAt < b.lastReadAt ? 1 : a.lastReadAt > b.lastReadAt ? -1 : byTitle(a, b);
  if (a.lastReadAt) return -1;
  if (b.lastReadAt) return 1;
  return byTitle(a, b);
}

function byTitle(a: LocalFile, b: LocalFile): number {
  return a.title.toLowerCase().localeCompare(b.title.toLowerCase()) || a.location.localeCompare(b.location);
}
