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
