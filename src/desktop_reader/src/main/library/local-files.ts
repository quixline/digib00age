// The comics on this PC as one list: those in watched folders and those opened on their own, each with the place saved
// for it and what was read from it. Ported from local_files.dart, less the downloads (the desktop app has none) and the
// server's answers (v2.12 Item 7): a comic that can be read is `notChecked` until the server has said whether it has it.
import { basename } from 'node:path';
import type { FromServer, LocalFile, LocalStatus, ServerComic, UnreadableNotice } from '../../shared/types.ts';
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
  /** When it came onto the list: when it was opened, or the file's own time in a folder (v2.18 Item 7). */
  added?: number | null;
}

/** What is known about the comics, looked up one at a time so a single card can be made as cheaply as all of them. */
export interface Lookups {
  details(location: string): FileDetails | null;
  comic(fingerprint: string): DeviceComic | null;
  /** What the server said for a fingerprint: an issue id, null for "not in its library", undefined if it hasn't said. */
  match(fingerprint: string): number | null | undefined;
  /** The server's details for an issue a file matched. */
  issue(id: number): ServerComic | null;
  /** When the server last said an issue's details (ms since 1970), or null. */
  checkedAt(id: number): number | null;
  /** The server couldn't be reached at the last try, so what it said may be out of date. */
  unreachable(): boolean;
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
    entries.push({ location: file.location, name: file.name, folder: tree, path: file.path, size: file.size > 0 ? file.size : null, modified: file.modified, opened: false, added: file.modified });
  }
  for (const file of opened) {
    if (covered.has(comparable(file.location))) continue;
    entries.push({ location: file.location, name: file.name, folder: null, path: '', size: null, modified: null, opened: true, added: file.addedAt });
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

/** What a matched comic is called: the server's series and number, as the web names it. Null if the server gives it neither. */
export function matchedTitle(issue: ServerComic): string | null {
  const series = issue.series?.trim();
  if (series) return issue.number ? `${series} #${issue.number}` : series;
  return issue.title?.trim() || null;
}

/** Where a readable comic stands with the server, and the issue it is. */
function standing(fingerprint: string | null, lookups: Lookups): { status: LocalStatus; issue: ServerComic | null } {
  const answer = fingerprint ? lookups.match(fingerprint) : undefined;
  if (answer === null) return { status: 'deviceOnly', issue: null };
  const issue = answer === undefined ? null : lookups.issue(answer);
  // An answer without its details is no answer yet.
  return issue ? { status: 'serverAndDevice', issue } : { status: 'notChecked', issue: null };
}

/** What the details panel and the star on a card say the server said. */
export function fromServer(issue: ServerComic, lookups: Lookups): FromServer {
  return {
    series: issue.series,
    number: issue.number,
    publisher: issue.publisher,
    year: issue.year,
    favourite: issue.favourite,
    rating: issue.rating,
    queued: issue.queued,
    checkedAt: lookups.checkedAt(issue.issueId),
    stale: lookups.unreachable(),
  };
}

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
  // Nothing is known of a file that can't be read, and nothing is asked of the server about it.
  const server = details && !missing ? standing(details.fingerprint, lookups) : null;
  return {
    location: entry.location,
    title: (server?.issue && matchedTitle(server.issue)) || titleOfFile(entry.name),
    fileName: entry.name || basename(entry.location),
    where: whereIsFile(entry.location),
    status: server?.status ?? null,
    issueId: server?.issue?.issueId ?? null,
    fromServer: server?.issue ? fromServer(server.issue, lookups) : null,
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
    comicInfo: details?.comicInfo ?? null,
    added: entry.added ?? null,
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
