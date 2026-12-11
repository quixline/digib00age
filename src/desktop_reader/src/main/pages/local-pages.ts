// Pages of a comic file on this computer or a network share. The window never names a
// file: the main process opens it (from the File menu) and hands back a token, and
// pages are asked for by token and number. A token is all the window can read.
import { randomBytes } from 'node:crypto';
import { ShownError } from '../../../../electron_shared/server-request.ts';
import { ArchiveUnreadable, sniffArchive } from '../archive/archive-kind.ts';
import { FormatError } from '../archive/format-error.ts';
import { fingerprintOf, pageOrder, readPages } from '../archive/fingerprint.ts';
import { FileZipSource, readZipEntry } from '../archive/zip-reader.ts';
import type { ZipEntry } from '../archive/zip-reader.ts';
import { PageCache, PageError } from './page-cache.ts';
import type { PageData } from './page-cache.ts';
import { MAX_PAGE_BYTES } from './server-pages.ts';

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

interface Open {
  source: FileZipSource;
  entries: ZipEntry[];
  names: string[];
}

export class LocalComics {
  readonly #cache: PageCache;
  readonly #open = new Map<string, Open>();

  constructor(cache = new PageCache()) {
    this.#cache = cache;
  }

  /**
   * Opens the comic at [path]. Throws a [ShownError] saying why a file can't be opened (a `.cbr`
   * has its own message, since local CBR is built later).
   */
  async open(path: string): Promise<OpenedComic> {
    const source = new FileZipSource(path);
    let pages;
    try {
      pages = await readPages(source);
    } catch (error) {
      if (error instanceof ArchiveUnreadable && error.reason === 'notSupported') {
        // A RAR is a real comic, only one this app can't open yet (local CBR is built later).
        const kind = await sniffArchive(source).catch(() => 'unknown');
        if (kind === 'rar4' || kind === 'rar5') throw new ShownError("This comic is a RAR file (.cbr), which this app can't open yet.");
      }
      if (error instanceof FormatError) throw new ShownError(error.message);
      const code = (error as NodeJS.ErrnoException).code;
      throw new ShownError(code === 'ENOENT' ? "That file couldn't be found." : "That file couldn't be opened.");
    }
    const names = pageOrder(pages);
    if (names.length === 0) throw new ShownError('This comic has no pages.');
    const token = `c${randomBytes(16).toString('hex')}`;
    this.#open.set(token, { source, entries: names.map((name) => pages.get(name)!), names });
    return { token, pageCount: names.length, fingerprint: fingerprintOf(pages), fileName: path.slice(Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\')) + 1) };
  }

  /** Lets go of an opened comic and the pages kept for it. */
  close(token: string): void {
    this.#open.delete(token);
    this.#cache.forget(`${token}/`);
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
    const entry = comic.entries[page];
    // The list says how big a page unpacks to, so a bad one is refused before it is unpacked.
    if (entry.size > MAX_PAGE_BYTES) throw new PageError(413, 'The page is too large to open.');
    try {
      const bytes = await readZipEntry(comic.source, entry);
      const dot = entry.name.lastIndexOf('.');
      return { bytes, type: TYPES[entry.name.slice(dot).toLowerCase()] ?? 'application/octet-stream' };
    } catch (error) {
      if (error instanceof FormatError) throw new PageError(500, error.message);
      throw new PageError(500, "The page couldn't be read from the file.");
    }
  }
}
