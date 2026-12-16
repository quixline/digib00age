// Folder View: one level of a folder-based Libraries tab (GET /api/library/tab/{id}/folder), and its search
// (GET /api/library/tab/{id}/search). Read field by field, like the library, so one odd entry never blanks the screen.
import { ShownError } from '../../../../electron_shared/server-request.ts';
import type { FolderContents, FolderEntry, FolderFile } from '../../shared/types.ts';
import { getJson } from './api.ts';
import { toSeriesIssue } from './detail.ts';
import { coverAddress } from './library.ts';

const TIMEOUT_MS = 30_000;
const MAX_PATH = 1000;
const MAX_QUERY = 200;

const isObject = (value: unknown): value is Record<string, unknown> => typeof value === 'object' && value !== null;
const text = (value: unknown): string | null => (typeof value === 'string' && value.trim() !== '' ? value : null);
const whole = (value: unknown): number | null => (typeof value === 'number' && Number.isSafeInteger(value) ? value : null);
const count = (value: unknown): number => (typeof value === 'number' && Number.isFinite(value) && value >= 0 ? Math.floor(value) : 0);

export function toFolderEntry(raw: unknown): FolderEntry | null {
  if (!isObject(raw)) return null;
  const name = text(raw.name);
  if (name === null) return null;
  return {
    name,
    issueCount: count(raw.issue_count),
    cover: coverAddress(raw.cover_path),
    hasFavourite: raw.has_favorite === true,
    hasFlagged: raw.has_flagged_review === true,
    yearMin: whole(raw.year_min),
    yearMax: whole(raw.year_max),
  };
}

/** A folder, as the server writes it for a search result ("." for the library's root, the system's separator between names), as "A/B" ('' for the root). */
export function folderOf(value: unknown): string {
  if (typeof value !== 'string') return '';
  const parts = value.split(/[\\/]/).filter((part) => part !== '' && part !== '.');
  return parts.join('/');
}

export function toFolderFile(raw: unknown): FolderFile | null {
  const issue = toSeriesIssue(raw);
  if (!issue || !isObject(raw)) return null;
  return { ...issue, series: text(raw.series) ?? '', folder: folderOf(raw.relative_folder), searchRank: whole(raw.search_rank) };
}

const listOf = <T>(value: unknown, read: (raw: unknown) => T | null): T[] | null =>
  Array.isArray(value) ? value.flatMap((raw) => { const item = read(raw); return item ? [item] : []; }) : null;

export function parseFolder(data: unknown): FolderContents | null {
  if (!isObject(data)) return null;
  const folders = listOf(data.folders, toFolderEntry);
  const files = listOf(data.files, toFolderFile);
  return folders && files ? { folders, files } : null;
}

export function parseFolderSearch(data: unknown): FolderFile[] | null {
  return isObject(data) ? listOf(data.results, toFolderFile) : null;
}

/** A path under a library's root the window may ask for: names joined by "/", none of them "." or "..", '' for the root. */
export function parseFolderPath(value: unknown): string | null {
  if (typeof value !== 'string' || value.length > MAX_PATH || value.includes('\0')) return null;
  if (value === '') return '';
  const names = value.split('/');
  return names.every((name) => name !== '' && name !== '.' && name !== '..') ? value : null;
}

/** A search the window may ask for: trimmed, 1 to 200 characters. */
export function parseFolderQuery(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const query = value.trim();
  return query !== '' && query.length <= MAX_QUERY ? query : null;
}

/** A tab that isn't folder-based is refused by the server with a 400; say so in plain words. */
async function ask(server: string, path: string): Promise<unknown> {
  try {
    return await getJson(server, path, { timeoutMs: TIMEOUT_MS, notFound: 'That library is no longer on the server.' });
  } catch (error) {
    if (error instanceof ShownError && error.status === 400) throw new ShownError("That library can't be shown as folders.", { status: 400 });
    throw error;
  }
}

function unreadable(server: string): ShownError {
  return new ShownError(`The server at ${server} gave an answer this app can't read.`);
}

export async function fetchFolder(server: string, tabId: number, path: string): Promise<FolderContents> {
  const folder = parseFolder(await ask(server, `/api/library/tab/${tabId}/folder?path=${encodeURIComponent(path)}`));
  if (!folder) throw unreadable(server);
  return folder;
}

export async function fetchFolderSearch(server: string, tabId: number, query: string): Promise<FolderFile[]> {
  const results = parseFolderSearch(await ask(server, `/api/library/tab/${tabId}/search?q=${encodeURIComponent(query)}`));
  if (!results) throw unreadable(server);
  return results;
}
