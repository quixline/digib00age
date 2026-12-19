// Talking to the library server. Every error thrown here has a message that can
// be shown to the person as it is.
import { createHash } from 'node:crypto';
import { createWriteStream } from 'node:fs';
import { mkdir, readdir, readFile, rename, rm, stat, utimes, writeFile } from 'node:fs/promises';
import { basename, dirname, join } from 'node:path';
import { pipeline } from 'node:stream/promises';
import { setTimeout } from 'node:timers';
import { log } from '../../../electron_shared/error-log.ts';
import { downloadsFolder, LAUNCHER_RECORD as RECORD } from '../../../electron_shared/launcher-downloads.ts';
import { serverRequest, ShownError } from '../../../electron_shared/server-request.ts';
import type { IssueInfo } from '../shared/types.ts';

const MAX_BYTES = 4 * 1024 ** 3;
const IDLE_MS = 60_000;
const DAY_MS = 24 * 60 * 60 * 1000;
const FOLDER_PREFIX = 'comic-';
/** How many folders of one comic may be beside each other (a copy a reader holds open stays where it is). */
const MAX_COPIES = 20;
const TYPES: Record<string, '.cbz' | '.cbr'> = {
  'application/vnd.comicbook+zip': '.cbz',
  'application/x-cbr': '.cbr',
};

export { downloadsFolder };

const stopped = () => new ShownError('The download stopped before it finished.');
const tooLarge = () => new ShownError('That comic is larger than the 4 GB limit.');

const request = (server: string, path: string, signal: AbortSignal) =>
  serverRequest(server, path, signal, "The server couldn't find that comic.");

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

/** A comic's folder: the same one every time for the same comic on the same server, and never one comic's for another's. */
export function comicFolderName(server: string, issueId: number): string {
  return FOLDER_PREFIX + createHash('sha256').update(`${server}\n${issueId}`).digest('hex').slice(0, 16);
}

/** The comic's file, and whether it was already here (nothing was downloaded) or has just been fetched. */
export interface Downloaded {
  file: string;
  reused: boolean;
}

interface KeptRecord {
  etag: string | null;
  lastModified: string | null;
  size: number;
  name: string;
  /** The server it came from, so a reader that isn't connected to it can say so (BUG-086). Older records have none. */
  server?: string;
}

/** What the server says about the file it is about to send. */
interface Validators {
  etag: string | null;
  lastModified: string | null;
  size: number | null;
}

/** Whether what the server says is what the record says: the comic hasn't changed. With nothing to go by, it isn't. */
function unchanged(record: KeptRecord, now: Validators): boolean {
  if (now.size === null || record.size !== now.size) return false;
  if (now.etag !== null) return record.etag === now.etag;
  return now.lastModified !== null && record.lastModified === now.lastModified;
}

/** A copy kept from an earlier Read that is still what the server has, or null. */
async function findKept(baseDir: string, base: string, now: Validators): Promise<string | null> {
  const names = (await readdir(baseDir).catch(() => [] as string[])).filter(
    (name) => name === base || new RegExp(`^${base}-\\d+$`).test(name),
  );
  for (const name of names) {
    const folder = join(baseDir, name);
    try {
      const record = JSON.parse(await readFile(join(folder, RECORD), 'utf8')) as KeptRecord;
      if (typeof record?.name !== 'string' || basename(record.name) !== record.name || !unchanged(record, now)) continue;
      const file = join(folder, record.name);
      if ((await stat(file)).size !== record.size) continue; // damaged or cut short since
      return file;
    } catch {
      // No record, or a file that isn't there: not a copy to trust.
    }
  }
  return null;
}

/** Adds the server to the record of a copy kept from before it was noted there. */
async function noteServer(folder: string, server: string): Promise<void> {
  try {
    const record = JSON.parse(await readFile(join(folder, RECORD), 'utf8')) as KeptRecord;
    if (record.server !== server) await writeFile(join(folder, RECORD), JSON.stringify({ ...record, server }));
  } catch {
    // The reader just isn't told where this copy came from.
  }
}

/**
 * Gets a comic onto this computer for the reader program. A copy kept from an earlier Read is used as it is when the
 * server says the comic hasn't changed (BUG-081); otherwise it is downloaded, into that comic's own folder.
 */
export async function downloadIssue(
  server: string,
  issueId: number,
  issue: IssueInfo,
  baseDir: string,
  onProgress: (received: number, total: number | null) => void,
  maxBytes = MAX_BYTES,
  idleMs = IDLE_MS,
  renameFile: (from: string, to: string) => Promise<void> = rename,
): Promise<Downloaded> {
  // Gives up if nothing arrives for a while; each chunk starts the wait again.
  const abort = new AbortController();
  const idle = setTimeout(() => abort.abort(), idleMs);
  let folder: string | null = null;
  let part: string | null = null;
  let created = false;
  try {
    const response = await request(server, `/api/issue/${issueId}/download`, abort.signal);
    const type = (response.headers.get('content-type') ?? '').split(';')[0].trim().toLowerCase();
    const ext = TYPES[type];
    if (!ext) throw new ShownError("The server didn't send a comic file.");
    const declared = Number(response.headers.get('content-length'));
    const total = declared > 0 ? declared : null;
    if (total !== null && total > maxBytes) throw tooLarge();

    await mkdir(baseDir, { recursive: true });
    const base = comicFolderName(server, issueId);
    const validators: Validators = {
      etag: response.headers.get('etag'),
      lastModified: response.headers.get('last-modified'),
      size: total,
    };
    // Only the headers have been read so far: a comic that is already here is never downloaded again.
    const kept = await findKept(baseDir, base, validators);
    if (kept) {
      // Using it counts, so the daily tidy leaves it.
      const now = new Date();
      await noteServer(dirname(kept), server);
      await utimes(dirname(kept), now, now).catch(() => {});
      return { file: kept, reused: true };
    }

    await cleanOldDownloads(baseDir); // the app stays open for days, so tidy as it goes
    folder = join(baseDir, base);
    try {
      await mkdir(folder);
      created = true;
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== 'EEXIST') throw error;
    }
    const name = safeFileName(issue.series, issue.number, ext);
    part = join(folder, `${name}.part`);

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
    await pipeline(arriving, createWriteStream(part));
    if (total !== null && received !== total) throw stopped();

    let file = join(folder, name);
    try {
      await renameFile(part, file);
    } catch (error) {
      // A reader has the earlier copy open (Windows won't replace it): the new one goes in a folder beside it.
      if (!['EBUSY', 'EPERM', 'EACCES'].includes((error as NodeJS.ErrnoException).code ?? '')) throw error;
      let beside: string | null = null;
      for (let n = 2; n <= MAX_COPIES && beside === null; n++) {
        const candidate = join(baseDir, `${base}-${n}`);
        try {
          await mkdir(candidate);
          beside = candidate;
        } catch (taken) {
          if ((taken as NodeJS.ErrnoException).code !== 'EEXIST') throw taken;
        }
      }
      if (beside === null) throw error;
      file = join(beside, name);
      await rename(part, file);
      folder = beside;
      created = true;
    }
    part = null;

    // What a later Read compares the server's comic with; without it the copy is simply never reused.
    const record: KeptRecord = { etag: validators.etag, lastModified: validators.lastModified, size: received, name, server };
    await writeFile(join(folder, RECORD), JSON.stringify(record)).catch(() => {});
    // Anything else in the folder is a copy of an earlier version, or of a name the comic had.
    for (const other of await readdir(folder).catch(() => [] as string[])) {
      if (other !== name && other !== RECORD) await rm(join(folder, other), { force: true }).catch(() => {});
    }
    return { file, reused: false };
  } catch (error) {
    // Only what this Read made is removed: a copy kept from an earlier one stays.
    if (folder && created) await removeFolderQuietly(folder); // never lets its own failure replace the real one
    else if (part) await rm(part, { force: true }).catch(() => {});
    if (error instanceof ShownError) throw error;
    log.warn('download', "A comic couldn't be saved on this computer", error);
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
