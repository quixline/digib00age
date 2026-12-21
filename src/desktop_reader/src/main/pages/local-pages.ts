// Pages of a comic file on this computer or a network share. The window never names a
// file: the main process opens it (from the File menu) and hands back a token, and
// pages are asked for by token and number. A token is all the window can read.
import { randomBytes } from 'node:crypto';
import { rm } from 'node:fs/promises';
import { homedir, tmpdir } from 'node:os';
import { basename, join } from 'node:path';
import { ShownError } from '../../../../electron_shared/server-request.ts';
import { ArchiveUnreadable } from '../archive/archive-kind.ts';
import { FormatError } from '../archive/format-error.ts';
import { fingerprintOf, pageOrder, readComicPages } from '../archive/fingerprint.ts';
import { ordinalsOf } from '../archive/rar-reader.ts';
import { rememberingFinder, unpackFile } from '../archive/rar-unpacker.ts';
import type { Bsdtar } from '../archive/rar-unpacker.ts';
import { FileZipSource, readZipEntry } from '../archive/zip-reader.ts';
import type { ZipEntry } from '../archive/zip-reader.ts';
import { fullWording } from '../library/unreadable.ts';
import { PageCache, PageError } from './page-cache.ts';
import type { PageData } from './page-cache.ts';
import { MAX_PAGE_BYTES } from './server-pages.ts';
import { SolidPages } from './solid-pages.ts';
import { log } from '../../../../electron_shared/error-log.ts';

/** How many pages after the one being read are unpacked ahead (a network share can be slow). */
const READ_AHEAD = 2;

const TYPES: Record<string, string> = {
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.png': 'image/png',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
  '.bmp': 'image/bmp',
};

/** What a comic that was opened tells the window. */
export interface OpenedComic {
  /**
   * What the window uses to ask for this comic's pages. Not a path, and not guessable. It starts with a letter
   * because the window's address for it is a host name, and a host of only digits would be read as an IP address.
   */
  token: string;
  pageCount: number;
  /** The file's name, without its folder, for the title bar. */
  fileName: string;
  /** Of its pages, which is what a saved place is kept by. */
  fingerprint: string;
}

/** A page's name, size and checksum, and where the page is: the same for a zip's entry and a RAR's. */
interface Page {
  readonly name: string;
  readonly size: number;
  readonly crc32: number;
}

type Open = {
  names: string[];
  pages: Page[];
} & (
  | { kind: 'zip'; source: FileZipSource; entries: ZipEntry[] }
  // A RAR that isn't solid: each page asked for by name. A solid one: pages come out of one run, in order (SolidPages).
  | { kind: 'rar'; path: string; solid: SolidPages | null }
);

/**
 * Where unpacked pages of solid RARs are kept while their comics are open. Emptied at start-up. On Linux the temp folder is
 * shared by everyone on the computer, so someone else could make this folder first and read or swap the pages; a per-user
 * cache folder is used there instead, as for the Reader Launcher's downloads (security review, 21 December 2026, finding 7).
 */
export function solidFolderFor(where: { platform: string; temp: string; home: string; env: Record<string, string | undefined> }): string {
  if (where.platform !== 'linux') return join(where.temp, 'digib00age-reader-solid');
  // Not inside the Launcher's own folder (digib00age-reader), which the reader treats as the Launcher's downloads.
  return join(where.env.XDG_CACHE_HOME || join(where.home, '.cache'), 'digib00age-reader-solid');
}

export const SOLID_FOLDER = solidFolderFor({ platform: process.platform, temp: tmpdir(), home: homedir(), env: process.env });

export interface LocalComicsOptions {
  cache?: PageCache;
  /** Finds the program that unpacks a RAR. */
  bsdtar?: () => Promise<Bsdtar>;
  /** Where the pages of an open solid RAR are written. */
  solidFolder?: string;
  /** The most a solid RAR's pages may come to, unpacked. */
  solidBudget?: number;
  /** The largest page opened; MAX_PAGE_BYTES unless a test says otherwise. */
  maxPageBytes?: number;
}

/** The most an open solid RAR's pages may take on disk: far more than any real comic. */
export const SOLID_BUDGET = 4 * 1024 * 1024 * 1024;

export class LocalComics {
  readonly #cache: PageCache;
  readonly #open = new Map<string, Open>();
  readonly #bsdtar: () => Promise<Bsdtar>;
  readonly #solidFolder: string;
  readonly #solidBudget: number;
  readonly #maxPage: number;

  constructor(options: LocalComicsOptions = {}) {
    this.#cache = options.cache ?? new PageCache();
    this.#bsdtar = options.bsdtar ?? rememberingFinder();
    this.#solidFolder = options.solidFolder ?? SOLID_FOLDER;
    this.#solidBudget = options.solidBudget ?? SOLID_BUDGET;
    this.#maxPage = options.maxPageBytes ?? MAX_PAGE_BYTES;
  }

  /** Deletes what an earlier run left behind (pages of a solid RAR that was open when the app stopped). */
  static deleteLeftovers(folder = SOLID_FOLDER): Promise<void> {
    return rm(folder, { recursive: true, force: true }).catch(() => {});
  }

  /**
   * Opens the comic at [path]. Throws a [ShownError] saying why a file can't be opened. A `.cbr` also needs the system's bsdtar, and
   * says so here, not page by page, if it isn't there.
   */
  async open(path: string): Promise<OpenedComic> {
    const source = new FileZipSource(path);
    let comic;
    try {
      comic = await readComicPages(source);
    } catch (error) {
      // The same words as the card and the panel: what is wrong, and what can be done if conversion helps.
      if (error instanceof ArchiveUnreadable) throw new ShownError(fullWording(error.reason));
      if (error instanceof FormatError) throw new ShownError(error.message);
      const code = (error as NodeJS.ErrnoException).code;
      log.warn('archive', `Couldn't open ${basename(path)}`, error);
      throw new ShownError(code === 'ENOENT' ? "That file couldn't be found." : "That file couldn't be opened.");
    }
    const names = pageOrder(comic.pages);
    if (names.length === 0) throw new ShownError('This comic has no pages.');
    const token = `c${randomBytes(16).toString('hex')}`;
    const pages = names.map((name) => comic.pages.get(name)!);
    if (comic.rar) {
      const bsdtar = this.#bsdtar;
      await bsdtar();
      const { listing, pages: entries } = comic.rar;
      let solid: SolidPages | null = null;
      if (listing.solid) {
        // Every page is unpacked to disk in one run, at the sizes the file's own headers give. A page over the limit is never
        // collected (asking for it is refused, as for any comic), and a comic whose pages come to more than the budget isn't
        // opened (security review, 21 December 2026, finding 2).
        const kept = pages.flatMap((page, index) => (page.size <= this.#maxPage ? [index] : []));
        if (kept.reduce((total, index) => total + pages[index].size, 0) > this.#solidBudget) {
          throw new ShownError('This comic is too large to open: its pages would need more than 4 GB of space while it is read.');
        }
        const places = ordinalsOf(listing);
        const pageOfOrdinal = new Map(kept.map((index) => [places.get(entries.get(names[index])!)!, index]));
        const files = listing.entries.filter((e) => !e.isDirectory);
        solid = new SolidPages(bsdtar, path, files, pageOfOrdinal, join(this.#solidFolder, token));
      }
      this.#open.set(token, { kind: 'rar', path, solid, names, pages });
    } else {
      this.#open.set(token, { kind: 'zip', source, entries: pages as ZipEntry[], names, pages });
    }
    return { token, pageCount: names.length, fingerprint: fingerprintOf(comic.pages), fileName: path.slice(Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\')) + 1) };
  }

  /** Lets go of an opened comic and the pages kept for it. */
  close(token: string): void {
    const comic = this.#open.get(token);
    this.#open.delete(token);
    this.#cache.forget(`${token}/`);
    if (comic?.kind === 'rar') void comic.solid?.close();
  }

  closeAll(): void {
    for (const token of [...this.#open.keys()]) this.close(token);
  }

  /** Page [page] (counting from 0) of an opened comic. Throws a [PageError]. */
  async page(token: string, page: number): Promise<PageData> {
    const comic = this.#open.get(token);
    if (!comic) throw new PageError(404, 'That comic is not open.');
    if (!Number.isSafeInteger(page) || page < 0 || page >= comic.names.length) throw new PageError(404, 'No such page.');
    const data = await this.#cache.get(`${token}/${page}`, () => this.#read(comic, page));
    for (let next = page + 1; next <= page + READ_AHEAD && next < comic.names.length; next++) {
      this.#cache.prefetch(`${token}/${next}`, () => this.#read(comic, next));
    }
    return data;
  }

  async #read(comic: Open, page: number): Promise<PageData> {
    const entry = comic.pages[page];
    // The list says how big a page unpacks to, so a bad one is refused before it is unpacked.
    if (entry.size > this.#maxPage) throw new PageError(413, 'The page is too large to open.');
    try {
      let bytes: Uint8Array;
      if (comic.kind === 'zip') bytes = await readZipEntry(comic.source, comic.entries[page]);
      else if (comic.solid) bytes = await comic.solid.page(page);
      else bytes = await unpackFile(await this.#bsdtar(), comic.path, entry.name, entry);
      const dot = entry.name.lastIndexOf('.');
      return { bytes, type: TYPES[entry.name.slice(dot).toLowerCase()] ?? 'application/octet-stream' };
    } catch (error) {
      if (error instanceof PageError) throw error;
      // The unpacker's own errors say what to show; a zip's FormatError does too.
      if (error instanceof FormatError || error instanceof ShownError) {
        log.warn('archive', `Page ${page + 1} couldn't be read`, error);
        throw new PageError(500, error.message);
      }
      log.warn('archive', `Page ${page + 1} couldn't be read`, error);
      throw new PageError(500, "The page couldn't be read from the file.");
    }
  }
}
