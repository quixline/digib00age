// The three ways the window reads a picture: <img src="dgb-server://page/12/3"> (page 3 of
// issue 12 on the saved server), <img src="dgb-server://cover/12/20261201"> (its cover, with the
// server's version stamp if it has one) and <img src="dgb-local://<token>/3"> (page 3 of a comic
// the main process opened) and <img src="dgb-local://covers/<fingerprint>"> (the small picture the
// device library keeps for a comic). Nothing else is served, and the window never supplies an
// address or a file path.
import type { Protocol } from 'electron';
import { COVER_NAME } from '../library/covers.ts';
import type { CoverStore } from '../library/covers.ts';
import type { LocalComics } from './local-pages.ts';
import { PageError } from './page-cache.ts';
import type { PageData } from './page-cache.ts';
import type { ServerPages } from './server-pages.ts';
import { log } from '../../../../electron_shared/error-log.ts';

export const SERVER_SCHEME = 'dgb-server';
export const LOCAL_SCHEME = 'dgb-local';

/** Must run before the app is ready. Standard and secure, so a page from a file can load pictures from them. */
export function registerPageSchemes(protocol: Pick<Protocol, 'registerSchemesAsPrivileged'>): void {
  const privileges = { standard: true, secure: true, supportFetchAPI: true };
  protocol.registerSchemesAsPrivileged([
    { scheme: SERVER_SCHEME, privileges },
    { scheme: LOCAL_SCHEME, privileges },
  ]);
}

export function handlePageSchemes(
  protocol: Pick<Protocol, 'handle'>,
  pages: ServerPages,
  comics: LocalComics,
  covers?: CoverStore,
): void {
  protocol.handle(SERVER_SCHEME, (request) => serverPageResponse(request, pages));
  protocol.handle(LOCAL_SCHEME, (request) => localPageResponse(request, comics, covers));
}

type Asked = Pick<Request, 'url' | 'method'>;

const NUMBER = /^(?:0|[1-9]\d{0,12})$/;
const TOKEN = /^c[0-9a-f]{32}$/;
const VERSION = /^[A-Za-z0-9._-]{1,40}$/;

/** `dgb-server://page/<issue>/<page>`: the issue and page, or null for anything else. */
export function parseServerUrl(url: string): { issue: number; page: number } | null {
  const parts = partsOf(url, SERVER_SCHEME);
  if (!parts || parts.length !== 3 || parts[0] !== 'page') return null;
  if (!NUMBER.test(parts[1]) || !NUMBER.test(parts[2])) return null;
  return { issue: Number(parts[1]), page: Number(parts[2]) };
}

/** `dgb-server://cover/<issue>[/<version>]`: the issue and the version stamp, or null for anything else. */
export function parseCoverUrl(url: string): { issue: number; version: string | null } | null {
  const parts = partsOf(url, SERVER_SCHEME);
  if (!parts || parts[0] !== 'cover' || parts.length < 2 || parts.length > 3) return null;
  if (!NUMBER.test(parts[1]) || (parts[2] !== undefined && !VERSION.test(parts[2]))) return null;
  return { issue: Number(parts[1]), version: parts[2] ?? null };
}

/** `dgb-local://<token>/<page>`: the token and page, or null for anything else. */
export function parseLocalUrl(url: string): { token: string; page: number } | null {
  const parts = partsOf(url, LOCAL_SCHEME);
  if (!parts || parts.length !== 2 || !TOKEN.test(parts[0]) || !NUMBER.test(parts[1])) return null;
  return { token: parts[0], page: Number(parts[1]) };
}

/** `dgb-local://covers/<fingerprint>`: the fingerprint, or null for anything else. Only 64 hex digits are ever taken, so no path can be named. */
export function parseLocalCoverUrl(url: string): string | null {
  const parts = partsOf(url, LOCAL_SCHEME);
  if (!parts || parts.length !== 2 || parts[0] !== 'covers' || !COVER_NAME.test(parts[1])) return null;
  return parts[1];
}

// The host and the path's pieces, in order. A query or fragment makes it not one of ours.
function partsOf(url: string, scheme: string): string[] | null {
  let parsed: URL;
  try {
    parsed = new URL(url);
  } catch {
    return null;
  }
  if (parsed.protocol !== `${scheme}:` || parsed.search || parsed.hash || parsed.username || parsed.password || parsed.port) {
    return null;
  }
  return [parsed.hostname, ...parsed.pathname.split('/').slice(1)];
}

export async function serverPageResponse(request: Asked, pages: ServerPages): Promise<Response> {
  const cover = parseCoverUrl(request.url);
  if (cover) {
    if (request.method !== 'GET') return refusal(405, 'Not a cover.');
    return answer(() => pages.cover(cover.issue, cover.version));
  }
  const wanted = parseServerUrl(request.url);
  if (request.method !== 'GET' || !wanted) return refusal(request.method !== 'GET' ? 405 : 404, 'Not a page.');
  return answer(() => pages.page(wanted.issue, wanted.page));
}

export async function localPageResponse(request: Asked, comics: LocalComics, covers?: CoverStore): Promise<Response> {
  const cover = parseLocalCoverUrl(request.url);
  if (cover) {
    if (request.method !== 'GET') return refusal(405, 'Not a cover.');
    const found = covers ? await covers.read(cover) : null;
    return found ? answer(async () => found) : refusal(404, 'No such cover.');
  }
  const wanted = parseLocalUrl(request.url);
  if (request.method !== 'GET' || !wanted) return refusal(request.method !== 'GET' ? 405 : 404, 'Not a page.');
  return answer(() => comics.page(wanted.token, wanted.page));
}

async function answer(get: () => Promise<PageData>): Promise<Response> {
  try {
    const page = await get();
    return new Response(page.bytes as Uint8Array<ArrayBuffer>, {
      status: 200,
      headers: {
        'Content-Type': page.type,
        'Content-Length': String(page.bytes.length),
        // The app keeps its own few pages; nothing should be kept anywhere else.
        'Cache-Control': 'no-store',
        'X-Content-Type-Options': 'nosniff',
      },
    });
  } catch (error) {
    if (error instanceof PageError) {
      // A page that isn't there is ordinary. A comic on this PC logs its own failures; the server's are logged here.
      if (error.status === 502) log.warn('pages', error.message);
      return refusal(error.status, error.message);
    }
    log.error('pages', "A page couldn't be read", error);
    return refusal(500, "The page couldn't be read.");
  }
}

function refusal(status: number, message: string): Response {
  return new Response(message, {
    status,
    headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
  });
}
