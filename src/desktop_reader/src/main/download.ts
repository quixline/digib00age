// Talking to the library server. Every error thrown here has a message that can
// be shown to the person as it is.
import { createWriteStream } from 'node:fs';
import { mkdir, mkdtemp, readdir, rename, rm, stat } from 'node:fs/promises';
import { basename, dirname, join } from 'node:path';
import { pipeline } from 'node:stream/promises';
import { setTimeout } from 'node:timers';
import type { IssueInfo } from '../shared/types.ts';

const MAX_BYTES = 4 * 1024 ** 3;
const IDLE_MS = 60_000;
const DAY_MS = 24 * 60 * 60 * 1000;
const FOLDER_PREFIX = 'comic-';
const TYPES: Record<string, '.cbz' | '.cbr'> = {
  'application/vnd.comicbook+zip': '.cbz',
  'application/x-cbr': '.cbr',
};

class ShownError extends Error {}

// The app passes in Electron's own, which trusts the certificates the system does.
let send: typeof fetch = fetch;
export function useFetch(replacement: typeof fetch): void {
  send = replacement;
}

/**
 * Where downloads go. On Linux the temp folder is shared between people and may
 * live in memory, so a per-user cache folder is used there instead.
 */
export function downloadsFolder(where: {
  platform: string;
  temp: string;
  home: string;
  env: Record<string, string | undefined>;
}): string {
  if (where.platform !== 'linux') return join(where.temp, 'digib00age-reader');
  const cache = where.env.XDG_CACHE_HOME || join(where.home, '.cache');
  return join(cache, 'digib00age-reader');
}

const stopped = () => new ShownError('The download stopped before it finished.');
const tooLarge = () => new ShownError('That comic is larger than the 4 GB limit.');

// A redirect is refused: it could send the request somewhere never allowed.
async function request(server: string, path: string, signal: AbortSignal): Promise<Response> {
  let response: Response;
  try {
    response = await send(server + path, { redirect: 'error', signal });
  } catch (error) {
    const cause = String((error as Error).cause ?? error);
    throw new ShownError(
      cause.includes('redirect')
        ? `The server at ${server} tried to redirect the app, which isn't allowed.`
        : `The server at ${server} didn't answer.`,
    );
  }
  if (response.status === 404) throw new ShownError("The server couldn't find that comic.");
  if (!response.ok) throw new ShownError(`The server answered with an error (${response.status}).`);
  return response;
}

export async function testServer(server: string): Promise<boolean> {
  try {
    const response = await request(server, '/api/ping', AbortSignal.timeout(5000));
    return (await response.json())?.status === 'ok';
  } catch {
    return false;
  }
}

export async function fetchIssue(server: string, issueId: number): Promise<IssueInfo> {
  const response = await request(server, `/api/issue/${issueId}`, AbortSignal.timeout(15_000));
  const data = await response.json().catch(() => null);
  if (typeof data?.series !== 'string') {
    throw new ShownError("The server didn't send the comic's details.");
  }
  return {
    series: data.series,
    number: typeof data.number === 'string' ? data.number : null,
    currentPage: Number.isInteger(data.current_page) ? data.current_page : 0,
  };
}

export function safeFileName(series: string, number: string | null, ext: '.cbz' | '.cbr'): string {
  const wanted = (number ? `${series} ${number}` : series).replace(/[<>:"/\\|?*\x00-\x1f]/g, '-');

  // Linux limits a file name by bytes, so count those rather than characters.
  let name = '';
  let size = 0;
  for (const character of wanted) {
    size += Buffer.byteLength(character);
    if (size > 120) break;
    name += character;
  }

  // Windows drops trailing dots and spaces; a leading dot hides the file on Linux.
  name = name.replace(/^[. ]+|[. ]+$/g, '') || 'comic';
  if (/^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?$/i.test(name)) name = `_${name}`;
  return name + ext;
}

export async function downloadIssue(
  server: string,
  issueId: number,
  issue: IssueInfo,
  baseDir: string,
  onProgress: (received: number, total: number | null) => void,
  maxBytes = MAX_BYTES,
  idleMs = IDLE_MS,
): Promise<string> {
  // Gives up if nothing arrives for a while; each chunk starts the wait again.
  const abort = new AbortController();
  const idle = setTimeout(() => abort.abort(), idleMs);
  let folder: string | null = null;
  try {
    const response = await request(server, `/api/issue/${issueId}/download`, abort.signal);
    const type = (response.headers.get('content-type') ?? '').split(';')[0].trim().toLowerCase();
    const ext = TYPES[type];
    if (!ext) throw new ShownError("The server didn't send a comic file.");
    const declared = Number(response.headers.get('content-length'));
    const total = declared > 0 ? declared : null;
    if (total !== null && total > maxBytes) throw tooLarge();

    await mkdir(baseDir, { recursive: true });
    await cleanOldDownloads(baseDir); // the app stays open for days, so tidy as it goes
    folder = await mkdtemp(join(baseDir, FOLDER_PREFIX));
    const file = join(folder, safeFileName(issue.series, issue.number, ext));

    let received = 0;
    async function* arriving() {
      try {
        for await (const chunk of response.body as unknown as AsyncIterable<Uint8Array>) {
          idle.refresh();
          received += chunk.length;
          if (received > maxBytes) throw tooLarge();
          onProgress(received, total);
          yield chunk;
        }
      } catch (error) {
        throw error instanceof ShownError ? error : stopped();
      }
    }
    await pipeline(arriving, createWriteStream(`${file}.part`));
    if (total !== null && received !== total) throw stopped();

    await rename(`${file}.part`, file);
    return file;
  } catch (error) {
    if (folder) await removeFolderQuietly(folder); // never lets its own failure replace the real one
    if (error instanceof ShownError) throw error;
    throw new ShownError("The comic couldn't be saved on this computer.", { cause: error });
  } finally {
    clearTimeout(idle);
    abort.abort(); // lets go of the connection if the body wasn't read
  }
}

/** Removes a folder, trying again briefly if something still holds it; a folder that stays is left for the daily tidy. */
export async function removeFolderQuietly(folder: string, remove: typeof rm = rm): Promise<void> {
  try {
    await remove(folder, { recursive: true, force: true, maxRetries: 3 });
  } catch {
    // e.g. EBUSY on Windows: the real reason for stopping matters more than this.
  }
}

export async function cleanOldDownloads(baseDir: string, now = Date.now()): Promise<void> {
  const names = await readdir(baseDir).catch(() => []);
  for (const name of names) {
    if (!name.startsWith(FOLDER_PREFIX)) continue;
    const folder = join(baseDir, name);
    try {
      if (now - (await stat(folder)).mtimeMs > DAY_MS) await rm(folder, { recursive: true, force: true });
    } catch {
      // Still open in a reader: it goes next time.
    }
  }
}

/** Removes the folder a download was saved in, once it is no use. Anything else is left alone. */
export async function removeDownload(file: string): Promise<void> {
  const folder = dirname(file);
  if (!basename(folder).startsWith(FOLDER_PREFIX)) return;
  await rm(folder, { recursive: true, force: true });
}
