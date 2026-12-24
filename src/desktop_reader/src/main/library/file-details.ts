// Reading what a comic's card shows, once, and keeping it: its page count, the fingerprint of its pages and its cover.
// Only the archive's list of files is read, and a zip's cover page; nothing else is unpacked.
import { access } from 'node:fs/promises';
import { basename } from 'node:path';
import { ArchiveUnreadable } from '../archive/archive-kind.ts';
import { FormatError } from '../archive/format-error.ts';
import { fingerprintOf, pageOrder, readComicPages } from '../archive/fingerprint.ts';
import { unpackFile } from '../archive/rar-unpacker.ts';
import type { Bsdtar } from '../archive/rar-unpacker.ts';
import { FileZipSource, readZipEntries, readZipEntry } from '../archive/zip-reader.ts';
import type { ZipEntry } from '../archive/zip-reader.ts';
import { MAX_PAGE_BYTES } from '../pages/server-pages.ts';
import type { ComicInfo } from '../../shared/types.ts';
import type { RarListing } from '../archive/rar-reader.ts';
import { MAX_COMIC_INFO_BYTES, parseComicInfo, pickComicInfo } from './comic-info.ts';
import type { DeviceStore, FileDetails } from './device-store.ts';
import type { Unreadable } from './unreadable.ts';
import { log } from '../../../../electron_shared/error-log.ts';

/** What the first read of a comic finds. */
export interface ComicFacts {
  pageCount: number;
  /** Of the pages, as every other copy of the comic has it; null for a comic with no pages. */
  fingerprint: string | null;
  /** The first page's picture, if it could be unpacked. */
  cover: Uint8Array | null;
  /** What its ComicInfo.xml says, if it has one that can be read (v2.18 Item 6). */
  comicInfo: ComicInfo | null;
}

/** How long the first page of a RAR may take to unpack for a cover before it is given up on. */
export const COVER_TIMEOUT_MS = 30000;

export interface InspectOptions {
  /** Finds the program that unpacks a RAR. Without it a RAR has no cover. */
  bsdtar?: () => Promise<Bsdtar>;
  /** The cover is already kept: only the rest is read. */
  skipCover?: boolean;
}

/**
 * Reads [location], a zip or a RAR. Throws [ArchiveUnreadable] or the error from the disk. A RAR's cover is its first page unpacked by
 * bsdtar, except for a solid RAR5, whose first page can take most of the file to reach (it has the stand-in cover, as on the mobile
 * app); a cover that can't be had leaves the comic readable, only without one.
 */
export async function inspectComic(location: string, options: InspectOptions = {}): Promise<ComicFacts> {
  const source = new FileZipSource(location);
  const comic = await readComicPages(source);
  const { kind, pages } = comic;
  const names = pageOrder(pages);
  if (names.length === 0) return { pageCount: 0, fingerprint: null, cover: null, comicInfo: null };
  if (kind !== 'zip') {
    const first = pages.get(names[0])!;
    let cover: Uint8Array | null = null;
    if (options.bsdtar && !options.skipCover && !comic.rar!.listing.solid && first.size <= MAX_PAGE_BYTES) {
      try {
        cover = await unpackFile(await options.bsdtar(), location, first.name, first, AbortSignal.timeout(COVER_TIMEOUT_MS));
      } catch {
        // No bsdtar, a page it can't give or a file that is slow: the stand-in cover.
      }
    }
    return { pageCount: names.length, fingerprint: fingerprintOf(pages), cover, comicInfo: await rarComicInfo(location, comic.rar!.listing, options) };
  }
  const first = pages.get(names[0])! as ZipEntry;
  let cover: Uint8Array | null = null;
  // A page the list says is huge is not worth unpacking for a thumbnail.
  if (first.size <= MAX_PAGE_BYTES && !options.skipCover) {
    try {
      cover = await readZipEntry(source, first);
    } catch (error) {
      if (!(error instanceof FormatError)) throw error;
    }
  }
  return { pageCount: names.length, fingerprint: fingerprintOf(pages), cover, comicInfo: await zipComicInfo(source) };
}

// A zip's ComicInfo.xml, checked against its checksum as a page is. The comic reads without it.
async function zipComicInfo(source: FileZipSource): Promise<ComicInfo | null> {
  try {
    const entry = pickComicInfo((await readZipEntries(source)).filter((e) => !e.name.endsWith('/')));
    if (!entry || entry.size > MAX_COMIC_INFO_BYTES) return null;
    return parseComicInfo(await readZipEntry(source, entry));
  } catch {
    return null;
  }
}

// A RAR's, unpacked on its own by bsdtar as the cover is, and checked against its checksum. None for a solid RAR, whose
// files can take most of it to reach.
async function rarComicInfo(location: string, listing: RarListing, options: InspectOptions): Promise<ComicInfo | null> {
  if (!options.bsdtar || listing.solid) return null;
  const entry = pickComicInfo(listing.entries.filter((e) => !e.isDirectory && !e.isLink && e.hasChecksum && e.size > 0));
  if (!entry || entry.size > MAX_COMIC_INFO_BYTES) return null;
  try {
    return parseComicInfo(await unpackFile(await options.bsdtar(), location, entry.name, entry, AbortSignal.timeout(COVER_TIMEOUT_MS)));
  } catch {
    return null;
  }
}

export interface DetailsOptions {
  /** Makes the small picture a card shows from a page and returns where it was kept, or null if it can't be made. */
  makeCover(fingerprint: string, page: Uint8Array): Promise<string | null>;
  /** Finds the program that unpacks a RAR, for its cover. */
  bsdtar?: () => Promise<Bsdtar>;
}

const fileExists = (path: string): Promise<boolean> =>
  access(path).then(
    () => true,
    () => false,
  );

export class FileDetailsReader {
  readonly #store: DeviceStore;
  readonly #options: DetailsOptions;
  // Files whose cover couldn't be made, so they aren't read again every time.
  readonly #noCover = new Set<string>();
  // Reads under way, so that a file asked for twice is read once.
  readonly #reading = new Map<string, Promise<FileDetails | null>>();
  // Why the files last tried can't be read, and which have gone. Kept while the app runs only: a file can be mended or put back.
  readonly #unreadable = new Map<string, Unreadable>();
  readonly #missing = new Set<string>();

  constructor(store: DeviceStore, options: DetailsOptions) {
    this.#store = store;
    this.#options = options;
  }

  /** Why the last read of [location] failed, or undefined if it didn't. */
  unreadable(location: string): Unreadable | undefined {
    return this.#unreadable.get(location);
  }

  /** Whether the last read of [location] found no such file. */
  isMissing(location: string): boolean {
    return this.#missing.has(location);
  }

  /** Looks for the file itself, for a comic whose folder can't say whether it is still there. True if it has changed (gone, or back). */
  async checkExists(location: string): Promise<boolean> {
    const there = await fileExists(location);
    const was = this.#missing.has(location);
    if (there) this.#missing.delete(location);
    else this.#missing.add(location);
    return was === there;
  }

  /**
   * The saved details, read afresh if [stamp] or [size] differs from what was saved or the cover has gone. [stamp] and
   * [size] are what is known about the file without opening it. Null if it can't be read. Never throws.
   */
  read(location: string, stamp: number | null, size: number | null): Promise<FileDetails | null> {
    const key = `${stamp}|${size}|${location}`;
    const under = this.#reading.get(key);
    if (under) return under;
    const started = this.#read(location, stamp, size).finally(() => this.#reading.delete(key));
    this.#reading.set(key, started);
    return started;
  }

  async #read(location: string, stamp: number | null, size: number | null): Promise<FileDetails | null> {
    try {
      const saved = this.#store.details(location);
      if (saved && saved.stamp === stamp && (size === null || saved.size === size) && (await this.#complete(saved))) {
        this.#forget(location);
        if (saved.comicInfoRead !== false) return saved;
        // Kept before ComicInfo was read: only that is read now, and the card stands as it was if it can't be.
        try {
          const facts = await inspectComic(location, { bsdtar: this.#options.bsdtar, skipCover: true });
          const details: FileDetails = { ...saved, comicInfo: facts.comicInfo, comicInfoRead: true };
          this.#store.saveDetails(details);
          return details;
        } catch (error) {
          log.warn('library', "Couldn't read a comic's ComicInfo", error);
          return saved;
        }
      }
      const facts = await inspectComic(location, { bsdtar: this.#options.bsdtar });
      this.#forget(location);
      if (facts.fingerprint === null) {
        // A comic with no pages is nothing to read or to tell apart.
        this.#unreadable.set(location, 'notSupported');
        return null;
      }
      let coverPath: string | null = null;
      if (facts.cover) coverPath = await this.#options.makeCover(facts.fingerprint, facts.cover).catch(() => null);
      if (coverPath === null) this.#noCover.add(location);
      const details: FileDetails = { location, size, stamp, pageCount: facts.pageCount, fingerprint: facts.fingerprint, coverPath, comicInfo: facts.comicInfo, comicInfoRead: true };
      try {
        this.#store.saveDetails(details);
      } catch (error) {
        // Read again next time.
        log.warn('library', "Couldn't keep a comic's details in the device library", error);
      }
      return details;
    } catch (error) {
      this.#forget(location);
      const name = basename(location);
      if (error instanceof ArchiveUnreadable) {
        this.#unreadable.set(location, error.reason);
        log.warn('files', `Can't read ${name}: ${error.reason}`);
      } else if (error instanceof FormatError) {
        this.#unreadable.set(location, 'damaged');
        log.warn('files', `${name} is damaged`, error);
      } else if ((error as NodeJS.ErrnoException).code === 'ENOENT') this.#missing.add(location);
      else {
        this.#unreadable.set(location, 'notSupported');
        log.warn('files', `Couldn't read ${name}`, error);
      }
      return null;
    }
  }

  #forget(location: string): void {
    this.#unreadable.delete(location);
    this.#missing.delete(location);
  }

  async #complete(saved: FileDetails): Promise<boolean> {
    if (saved.fingerprint === null) return false;
    if (saved.coverPath === null) return this.#noCover.has(saved.location);
    return fileExists(saved.coverPath);
  }
}
