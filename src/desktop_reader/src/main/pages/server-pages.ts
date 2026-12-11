// Pages of a comic on the server. The address is always the one saved in the settings,
// read at each request: a window can name an issue and a page, never a place to ask.
import { serverRequest, ShownError } from '../../../../electron_shared/server-request.ts';
import { PageCache, PageError } from './page-cache.ts';
import type { PageData } from './page-cache.ts';

/** How long one page may take. A page is a few megabytes at most, over a home network. */
const PAGE_TIMEOUT_MS = 30_000;
/** The largest page taken. A real scan is far under this; it stops a wrong answer filling memory. */
export const MAX_PAGE_BYTES = 128 * 1024 * 1024;
/** How many pages after the one being read are fetched ahead. The server sends no cache headers for pages. */
const READ_AHEAD = 2;
const NO_SUCH_PAGE = 'The server has no such page.';
/** Covers are small and many are on screen at once; a page's budget is not shared with them. */
const COVER_BUDGET = 64 * 1024 * 1024;
const COVER_TIMEOUT_MS = 20_000;
const MAX_COVER_BYTES = 16 * 1024 * 1024;

export interface ServerPagesDeps {
  /** The saved server as its origin, or null if none is set. */
  getServer(): string | null;
}

export class ServerPages {
  readonly #deps: ServerPagesDeps;
  readonly #cache: PageCache;
  readonly #counts = new Map<string, number>();
  readonly #covers = new PageCache(COVER_BUDGET);

  constructor(deps: ServerPagesDeps, cache = new PageCache()) {
    this.#deps = deps;
    this.#cache = cache;
  }

  /** How many pages the issue has. Throws a [ShownError], its message fit to show as it is. */
  async pageCount(issue: number): Promise<number> {
    const server = this.#server();
    const response = await serverRequest(
      server,
      `/api/issue/${issue}/pages`,
      AbortSignal.timeout(PAGE_TIMEOUT_MS),
      "The server couldn't find that comic.",
    );
    const count = (await response.json().catch(() => null))?.page_count;
    if (!Number.isSafeInteger(count) || count < 0) {
      throw new ShownError(`The server at ${server} gave an answer this app can't read.`);
    }
    this.#counts.set(countKey(server, issue), count);
    return count;
  }

  /** Page [page] (counting from 0) of the issue. Throws a [PageError]. */
  async page(issue: number, page: number): Promise<PageData> {
    if (!Number.isSafeInteger(issue) || issue < 1) throw new PageError(404, 'No such comic.');
    if (!Number.isSafeInteger(page) || page < 0) throw new PageError(404, 'No such page.');
    const server = this.#server();
    const data = await this.#get(server, issue, page);
    // Ahead of the reader, and no further than the last page once that is known.
    const count = this.#counts.get(countKey(server, issue)) ?? Infinity;
    for (let next = page + 1; next <= page + READ_AHEAD && next < count; next++) {
      this.#cache.prefetch(pageKey(server, issue, next), () => this.#fetch(server, issue, next));
    }
    return data;
  }

  /**
   * The cover of an issue. [version] is the stamp the server puts on the address when the archive changes,
   * so a changed cover is a different cover here too. Throws a [PageError].
   */
  async cover(issue: number, version: string | null): Promise<PageData> {
    if (!Number.isSafeInteger(issue) || issue < 1) throw new PageError(404, 'No such comic.');
    const server = this.#server();
    return this.#covers.get(`${server}|${issue}|${version ?? ''}`, async () => {
      try {
        const query = version ? `?v=${encodeURIComponent(version)}` : '';
        const response = await serverRequest(server, `/api/cover/${issue}${query}`, AbortSignal.timeout(COVER_TIMEOUT_MS), 'The server has no cover for that.');
        const type = (response.headers.get('content-type') ?? '').split(';')[0].trim().toLowerCase();
        if (!type.startsWith('image/')) throw new ShownError('The server answered with something that is not a picture.');
        const bytes = new Uint8Array(await response.arrayBuffer());
        if (bytes.length > MAX_COVER_BYTES) throw new ShownError('The cover is too large to show.');
        return { bytes, type };
      } catch (error) {
        if (!(error instanceof ShownError)) throw new PageError(502, `The server at ${server} didn't answer.`);
        throw new PageError(error.status === 404 ? 404 : 502, error.message);
      }
    });
  }

  /** Lets go of the pages kept for an issue, for when the reader moves on. */
  forget(issue: number): void {
    const server = this.#deps.getServer();
    if (server) this.#cache.forget(`${server}|${issue}|`);
  }

  #server(): string {
    const server = this.#deps.getServer();
    if (!server) throw new PageError(404, 'No server is set.');
    return server;
  }

  #get(server: string, issue: number, page: number): Promise<PageData> {
    return this.#cache.get(pageKey(server, issue, page), () => this.#fetch(server, issue, page));
  }

  async #fetch(server: string, issue: number, page: number): Promise<PageData> {
    const signal = AbortSignal.timeout(PAGE_TIMEOUT_MS);
    try {
      const response = await serverRequest(server, `/api/page/${issue}/${page}`, signal, NO_SUCH_PAGE);
      const type = (response.headers.get('content-type') ?? '').split(';')[0].trim().toLowerCase();
      if (!type.startsWith('image/')) throw new ShownError('The server answered with something that is not a picture.');
      const declared = Number(response.headers.get('content-length'));
      if (declared > MAX_PAGE_BYTES) throw new ShownError('The page is too large to open.');
      const bytes = new Uint8Array(await response.arrayBuffer());
      if (bytes.length > MAX_PAGE_BYTES) throw new ShownError('The page is too large to open.');
      return { bytes, type };
    } catch (error) {
      // A page the server hasn't got is a 404 to the window; anything else is the server's trouble.
      if (!(error instanceof ShownError)) throw new PageError(502, `The server at ${server} didn't answer.`);
      throw new PageError(error.message === NO_SUCH_PAGE ? 404 : 502, error.message);
    }
  }
}

const pageKey = (server: string, issue: number, page: number) => `${server}|${issue}|${page}`;
const countKey = (server: string, issue: number) => `${server}|${issue}`;
