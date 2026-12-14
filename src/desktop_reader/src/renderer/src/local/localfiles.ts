// What the Local files page does with the comics it is given: which pills there are, what a search matches, what the words
// under a card say, and the folder levels of Folder view. Plain functions, so they can be tested without a window.
import type { FromServer, LocalChange, LocalFile, LocalFolder, LocalSnapshot, LocalStatus } from '../../../shared/types.ts';

// --- keeping the snapshot up to date ---

/** A change merged into what is shown: the cards that were read are swapped in where they are, and the folders and counts replaced. */
export function applyChange(snapshot: LocalSnapshot, change: LocalChange): LocalSnapshot {
  let files = snapshot.files;
  if (change.cards.length > 0) {
    const byLocation = new Map(change.cards.map((card) => [card.location, card]));
    files = files.map((file) => byLocation.get(file.location) ?? file);
  }
  return { ...snapshot, files, folders: change.folders, scanning: change.scanning, pending: change.pending };
}

/** One card swapped for a newer copy of itself (after Mark as read). */
export function replaceFile(snapshot: LocalSnapshot, card: LocalFile): LocalSnapshot {
  return { ...snapshot, files: snapshot.files.map((file) => (file.location === card.location ? card : file)) };
}

// --- the pills ---

export type PillId = 'all' | LocalStatus;

export const PILL_LABELS: Record<PillId, string> = {
  all: 'All',
  serverAndDevice: 'Server + Device',
  deviceOnly: 'Device only',
  notChecked: 'Not checked yet',
};
const PILL_ORDER: PillId[] = ['all', 'serverAndDevice', 'deviceOnly', 'notChecked'];

export interface Pill {
  id: PillId;
  label: string;
  count: number;
}

/**
 * The pills to show. None with no server (there is nothing to tell apart). With one, All and each answer that has any comics:
 * until matching exists that is All and Not checked yet, as board 30 draws it.
 */
export function pillsFor(files: readonly LocalFile[], server: boolean): Pill[] {
  if (!server || files.length === 0) return [];
  const counts = new Map<PillId, number>([['all', files.length]]);
  for (const file of files) if (file.status) counts.set(file.status, (counts.get(file.status) ?? 0) + 1);
  return PILL_ORDER.filter((id) => (counts.get(id) ?? 0) > 0).map((id) => ({ id, label: PILL_LABELS[id], count: counts.get(id) ?? 0 }));
}

// --- search and filter ---

/** What a search looks through: the title, the file's name and where it is. Every word typed has to be found. */
export function matchesQuery(file: LocalFile, query: string): boolean {
  const words = query.toLowerCase().split(/\s+/).filter((w) => w !== '');
  if (words.length === 0) return true;
  const haystack = `${file.title}\n${file.fileName}\n${file.path}\n${file.folder ?? ''}`.toLowerCase();
  return words.every((word) => haystack.includes(word));
}

export function filterFiles(files: readonly LocalFile[], pill: PillId, query: string): LocalFile[] {
  return files.filter((file) => (pill === 'all' || file.status === pill) && matchesQuery(file, query));
}

/** "1,290 Files". */
export function fileCount(n: number): string {
  return `${n.toLocaleString('en-GB')} ${n === 1 ? 'File' : 'Files'}`;
}

// --- the words on a card ---

export type PlaceState = 'unread' | 'progress' | 'read';

export const placeState = (file: LocalFile): PlaceState => (file.readState === 'read' ? 'read' : file.readState === 'reading' ? 'progress' : 'unread');

/** "Page 9 of 24", "Read" or "Unread". */
export function placeWords(file: LocalFile): string {
  const state = placeState(file);
  if (state === 'read') return 'Read';
  if (state === 'unread' || file.pageCount === null) return 'Unread';
  return `Page ${Math.min(file.currentPage + 1, file.pageCount)} of ${file.pageCount}`;
}

/** How far through, 0 to 100, for the bar on the cover. */
export function placePercent(file: LocalFile): number {
  if (placeState(file) !== 'progress' || !file.pageCount) return 0;
  return Math.max(0, Math.min(100, Math.round(((file.currentPage + 1) / file.pageCount) * 100)));
}

export type CardTone = 'read' | 'progress' | 'unread' | 'device' | 'both' | 'notChecked' | 'problem' | 'checking';

/** The line under a card and the colour of its dot. With no server it says how far you are; with one, where the comic is. */
export function cardLine(file: LocalFile, server: boolean): { text: string; tone: CardTone } {
  if (file.missing) return { text: "Can't find this file", tone: 'problem' };
  if (file.unreadable) return { text: file.unreadable.short, tone: 'problem' };
  if (file.checking) return { text: 'Reading…', tone: 'checking' };
  if (!server) return { text: placeWords(file), tone: placeState(file) };
  if (file.status === 'serverAndDevice') return { text: PILL_LABELS.serverAndDevice, tone: 'both' };
  if (file.status === 'deviceOnly') return { text: PILL_LABELS.deviceOnly, tone: 'device' };
  return { text: PILL_LABELS.notChecked, tone: 'notChecked' };
}

/** A file's size as a person says it: "48 MB". */
export function sizeWords(bytes: number | null): string | null {
  if (bytes === null || bytes <= 0) return null;
  if (bytes < 1024 * 1024) return `${Math.max(1, Math.round(bytes / 1024))} KB`;
  const mb = bytes / (1024 * 1024);
  if (mb < 1024) return `${mb >= 100 ? Math.round(mb) : Math.round(mb * 10) / 10} MB`;
  return `${Math.round((bytes / 1024 ** 3) * 10) / 10} GB`;
}

/** What the details panel says about the comic's standing, in the panel's wording. */
export function statusNote(file: LocalFile, server: boolean): { title: string; text: string; tone: 'info' | 'warn' } {
  if (file.missing) {
    return { title: "Can't find this file.", text: 'It may have been moved, renamed or deleted. If it is still in a watched folder, it is found again at the next check.', tone: 'warn' };
  }
  if (file.unreadable) {
    return { title: `${file.unreadable.short}.`, text: [file.unreadable.sentence, file.unreadable.hint].filter(Boolean).join(' '), tone: 'warn' };
  }
  if (!server) return { title: 'On this PC.', text: 'No server is connected, so your place is kept on this PC only.', tone: 'info' };
  if (file.status === 'serverAndDevice') return { title: 'Server + Device.', text: 'This comic is in your server library. Your place is kept in step.', tone: 'info' };
  if (file.status === 'deviceOnly') return { title: 'Device only.', text: 'This comic is not in your server library.', tone: 'info' };
  return { title: 'Not checked yet.', text: "This comic hasn't been compared with your server library yet.", tone: 'info' };
}

// --- what the server said ---

/** One line of the "From your server" box. [kind] says how the value is drawn. */
export interface ServerRow {
  label: string;
  value: string;
  kind: 'text' | 'favourite' | 'stars' | 'muted';
}

/** The lines of the box: what the server has no value for (no publisher, no year) is left out; favourite, rating and queue are always said. */
export function serverRows(from: FromServer): ServerRow[] {
  const rows: ServerRow[] = [];
  const text = (label: string, value: string | null) => {
    if (value !== null && value.trim() !== '') rows.push({ label, value: value.trim(), kind: 'text' });
  };
  text('Series', from.series);
  const number = from.number?.trim().replace(/^#/, '') ?? '';
  text('Issue', number !== '' ? `#${number}` : null);
  text('Publisher', from.publisher);
  text('Year', from.year !== null ? String(from.year) : null);
  rows.push({ label: 'Favourite', value: from.favourite ? 'Yes' : 'No', kind: from.favourite ? 'favourite' : 'text' });
  rows.push(from.rating ? { label: 'Your rating', value: String(from.rating), kind: 'stars' } : { label: 'Your rating', value: 'Not rated', kind: 'muted' });
  rows.push({ label: 'Reading queue', value: from.queued ? 'In your queue' : 'Not in your queue', kind: 'text' });
  return rows;
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/** "As of 12 Dec, 14:52", in the PC's own time; null if the time wasn't kept. */
export function asOfWords(checkedAt: number | null): string | null {
  if (checkedAt === null) return null;
  const at = new Date(checkedAt);
  const pad = (n: number) => String(n).padStart(2, '0');
  return `As of ${at.getDate()} ${MONTHS[at.getMonth()]}, ${pad(at.getHours())}:${pad(at.getMinutes())}`;
}

// --- Folder view: one level at a time ---

/** Where Folder view is: the root, or a watched folder (by its path) and the folders below it (names joined by "/"). */
export interface Place {
  tree: string | null;
  sub: string;
}
export const ROOT: Place = { tree: null, sub: '' };

export interface FolderItem {
  kind: 'folder';
  name: string;
  /** Where opening it goes. */
  to: Place;
  /** How many comics are in it and the folders under it. */
  count: number;
  /** A cover from somewhere under it, if one has been made. */
  cover: string | null;
  reachable: boolean;
}
export interface FileItem {
  kind: 'file';
  file: LocalFile;
}
export type LevelItem = FolderItem | FileItem;

const byName = (a: string, b: string) => a.localeCompare(b, 'en-GB', { numeric: true, sensitivity: 'base' });

/** The last name of a path of either kind of slash. */
export function lastName(path: string): string {
  const names = path.split(/[\\/]/).filter((n) => n !== '');
  return names.length > 0 ? names[names.length - 1] : path;
}

/**
 * What is at [place]: the folders first, A to Z (from the disk, so never in any other order), then the comics, in the order
 * given. The root holds each watched folder and the comics opened on their own.
 */
export function levelAt(files: readonly LocalFile[], folders: readonly LocalFolder[], place: Place): LevelItem[] {
  if (place.tree === null) {
    const items: FolderItem[] = folders
      .map((folder) => {
        const inside = files.filter((f) => f.folder === folder.tree);
        return {
          kind: 'folder' as const,
          name: folder.tree,
          to: { tree: folder.tree, sub: '' },
          count: inside.length,
          cover: inside.find((f) => f.cover)?.cover ?? null,
          reachable: folder.reachable,
        };
      })
      .sort((a, b) => byName(a.name, b.name));
    return [...items, ...files.filter((f) => f.folder === null).map((file) => ({ kind: 'file' as const, file }))];
  }
  const prefix = place.sub === '' ? '' : `${place.sub}/`;
  const subs = new Map<string, LocalFile[]>();
  const here: LocalFile[] = [];
  for (const file of files) {
    if (file.folder !== place.tree) continue;
    if (file.path === place.sub) here.push(file);
    else if (file.path.startsWith(prefix)) {
      const name = file.path.slice(prefix.length).split('/')[0];
      const list = subs.get(name);
      if (list) list.push(file);
      else subs.set(name, [file]);
    }
  }
  const items: FolderItem[] = [...subs.entries()]
    .map(([name, inside]) => ({
      kind: 'folder' as const,
      name,
      to: { tree: place.tree, sub: `${prefix}${name}` },
      count: inside.length,
      cover: inside.find((f) => f.cover)?.cover ?? null,
      reachable: true,
    }))
    .sort((a, b) => byName(a.name, b.name));
  return [...items, ...here.map((file) => ({ kind: 'file' as const, file }))];
}

/** The place one level up, or null at the root. */
export function parentOf(place: Place): Place | null {
  if (place.tree === null) return null;
  if (place.sub === '') return ROOT;
  const cut = place.sub.lastIndexOf('/');
  return { tree: place.tree, sub: cut < 0 ? '' : place.sub.slice(0, cut) };
}

export function samePlace(a: Place, b: Place): boolean {
  return a.tree === b.tree && a.sub === b.sub;
}

/** The trail above the heading: "LOCAL FILES › D:\Comics › Saltmarsh". */
export function trail(place: Place): string {
  if (place.tree === null) return 'LOCAL FILES';
  return ['LOCAL FILES', place.tree, ...place.sub.split('/').filter((n) => n !== '')].join(' › ');
}

/** The heading's name for a place: the folder's own name. */
export function placeName(place: Place): string {
  if (place.tree === null) return 'Local files';
  return place.sub === '' ? lastName(place.tree) : lastName(place.sub);
}

/** "5 Items". */
export function itemCount(n: number): string {
  return `${n.toLocaleString('en-GB')} ${n === 1 ? 'Item' : 'Items'}`;
}

/** The folder under a folder card: "18 comics". */
export function folderCountWords(item: FolderItem): string {
  return item.reachable ? `${item.count.toLocaleString('en-GB')} ${item.count === 1 ? 'comic' : 'comics'}` : "Can't be reached";
}
