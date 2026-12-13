// A comic's saved place on this PC, kept by the fingerprint of its pages (v2.12 Item 6). The mobile app's rules
// (device_library.dart openDeviceComic, reader_screen.dart): opening a known comic keeps its place and only refreshes the
// name and location it is labelled with; a new one starts unread; a one-page comic is read on opening; each page turn
// saves the place; opening is not reading.
import { turnedTo } from './device-store.ts';
import type { DeviceComic, DeviceStore } from './device-store.ts';

/** Which comic this is, as the reader knows it. */
export interface ComicIdentity {
  fingerprint: string;
  name: string;
  location: string;
  pageCount: number;
}

export interface OpenedPlace {
  comic: DeviceComic;
  /** The page to open at, counting from 0. */
  startPage: number;
}

/** Finds or makes the comic's place and keeps it. Throws if the database can't be written. */
export function openPlace(store: DeviceStore, identity: ComicIdentity, now: Date): OpenedPlace {
  const known = store.findComic(identity.fingerprint);
  let comic: DeviceComic = known
    ? { ...known, name: identity.name, location: identity.location, pageCount: identity.pageCount }
    : { ...identity, currentPage: 0, status: 'unread', lastReadAt: null };
  // A comic of one page has nothing to turn to: opening it is reading it.
  if (identity.pageCount === 1 && comic.status !== 'read') comic = { ...comic, currentPage: 0, status: 'read', lastReadAt: now.toISOString() };
  store.saveComic(comic);
  return { comic, startPage: Math.min(Math.max(comic.currentPage, 0), Math.max(identity.pageCount - 1, 0)) };
}

/** The server, as far as opening a comic needs it. */
export interface PlaceServer {
  /** Sends the places waiting to go, giving up after [ms]. */
  send(ms: number): Promise<void>;
  /** Asks about this comic and keeps what comes back. */
  ask(identity: ComicIdentity): Promise<void>;
}

/** How long opening a comic waits for the server before using the place saved on this PC. */
export const SERVER_WAIT_MS = 2000;

/**
 * As [openPlace], but the place is brought up to date with the server's first, so a comic read elsewhere opens where it was
 * left (BUG-084). Places waiting on this PC are sent before asking, and one found to be newer than the server's afterwards,
 * so the newest reading is the one opened. A server that is slow or away costs [limitMs] at most.
 */
export async function openPlaceFromServer(
  store: DeviceStore,
  identity: ComicIdentity,
  now: Date,
  server: PlaceServer | null,
  limitMs = SERVER_WAIT_MS,
): Promise<OpenedPlace> {
  const here = openPlace(store, identity, now);
  if (!server) return here;
  let timer: ReturnType<typeof setTimeout> | undefined;
  const caughtUp = (async () => {
    await server.send(limitMs);
    await server.ask(identity);
    await server.send(limitMs);
  })().catch(() => {}); // the place on this PC will do
  await Promise.race([caughtUp, new Promise<void>((resolve) => (timer = setTimeout(resolve, limitMs)))]);
  clearTimeout(timer);
  return openPlace(store, identity, now);
}

/** The comic's place after the reader reached [page]; kept, and returned. Throws if the database can't be written. */
export function savePage(store: DeviceStore, comic: DeviceComic, page: number, now: Date): DeviceComic {
  const next = turnedTo(comic, page, now);
  store.saveComic(next);
  return next;
}

/** Marks a comic read or unread and returns its place to the first page, as "Mark as read" does on the mobile app. */
export function markPlace(store: DeviceStore, identity: ComicIdentity, read: boolean, now: Date): DeviceComic {
  const known = store.findComic(identity.fingerprint);
  const comic: DeviceComic = {
    ...(known ?? { ...identity, currentPage: 0, status: 'unread', lastReadAt: null }),
    // Dated, so that it can be carried to the server if the file is matched later.
    currentPage: 0,
    status: read ? 'read' : 'unread',
    lastReadAt: now.toISOString(),
  };
  store.saveComic(comic);
  return comic;
}
