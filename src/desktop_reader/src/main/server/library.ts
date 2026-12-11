// The server's library as cards (GET /api/library): what Browse shows. The answer is read field by field, so an
// older server that lacks a field, or one card with a wrong value, never stops the rest from showing.
import { ShownError } from '../../../../electron_shared/server-request.ts';
import type { LibraryCard, LibraryScope } from '../../shared/types.ts';
import { getJson } from './api.ts';

const TIMEOUT_MS = 30_000;
const MAX_QUERY = 200;

const isObject = (value: unknown): value is Record<string, unknown> => typeof value === 'object' && value !== null;
const text = (value: unknown): string | null => (typeof value === 'string' && value.trim() !== '' ? value : null);
const count = (value: unknown): number => (typeof value === 'number' && Number.isFinite(value) && value >= 0 ? Math.floor(value) : 0);
const whole = (value: unknown): number | null => (typeof value === 'number' && Number.isSafeInteger(value) ? value : null);
const flag = (value: unknown, fallback = false): boolean => (typeof value === 'boolean' ? value : fallback);
const words = (value: unknown): string[] => (Array.isArray(value) ? value.filter((v): v is string => typeof v === 'string' && v !== '') : []);

/** `/api/cover/42?v=2026…` as the window's address for it, `dgb-server://cover/42/2026…`, or null if it is not a cover path. */
export function coverAddress(path: unknown): string | null {
  if (typeof path !== 'string') return null;
  const match = /^\/api\/cover\/(\d{1,12})(?:\?v=([A-Za-z0-9._-]{1,40}))?$/.exec(path);
  if (!match) return null;
  return `dgb-server://cover/${match[1]}${match[2] ? `/${match[2]}` : ''}`;
}

/** One card from the server's words, or null if it has no usable id and name. */
export function toCard(raw: unknown): LibraryCard | null {
  if (!isObject(raw)) return null;
  const id = whole(raw.series_anchor_id);
  const name = text(raw.series);
  if (id === null || id <= 0 || name === null) return null;
  const issueCount = count(raw.issue_count);
  const unreadCount = count(raw.unread_count);
  const readCount = count(raw.read_count);
  const readingCount = count(raw.reading_count);
  const added = typeof raw.date_added === 'string' ? Date.parse(raw.date_added) : NaN;
  const rating = whole(raw.personal_rating);
  return {
    id,
    name,
    publisher: text(raw.publisher),
    year: whole(raw.year),
    genres: words(raw.genres),
    formats: words(raw.formats),
    ageRatings: words(raw.age_ratings),
    writers: words(raw.writers),
    hasBw: flag(raw.has_bw),
    issueCount,
    unreadCount,
    readCount,
    readingCount,
    // A server that predates the flags can't know about "up next", so Reading is just part-read there.
    matchUnread: flag(raw.match_unread, unreadCount === issueCount),
    matchReading: flag(raw.match_reading, readingCount > 0),
    matchRead: flag(raw.match_read, readCount > 0),
    favourite: flag(raw.favorites),
    flagged: flag(raw.flagged_for_review),
    rating: rating !== null && rating >= 1 && rating <= 5 ? rating : null,
    cover: coverAddress(raw.cover_path),
    formatGroup: text(raw.format_group) ?? 'Series',
    summary: text(raw.summary),
    pageCount: whole(raw.page_count),
    currentPage: count(raw.current_page),
    linkAsIssue: flag(raw.link_as_issue),
    number: text(raw.number),
    latestYear: whole(raw.latest_year) ?? whole(raw.year),
    latestMonth: whole(raw.latest_month) ?? whole(raw.month),
    addedAt: Number.isNaN(added) ? 0 : added,
  };
}

/** The cards in an answer, or null if it isn't a list. */
export function parseLibrary(data: unknown): LibraryCard[] | null {
  if (!Array.isArray(data)) return null;
  return data.flatMap((entry) => {
    const card = toCard(entry);
    return card ? [card] : [];
  });
}

/** The library of [server], or of one Libraries tab. Throws a [ShownError] fit to show as it is. */
export async function fetchLibrary(server: string, scope: LibraryScope): Promise<LibraryCard[]> {
  const path =
    scope.tabId !== null
      ? `/api/library?tab_id=${scope.tabId}`
      : scope.query
        ? `/api/library?q=${encodeURIComponent(scope.query)}`
        : '/api/library';
  const data = await getJson(server, path, {
    timeoutMs: TIMEOUT_MS,
    notFound: scope.tabId === null ? "The server couldn't find its library." : 'That library is no longer on the server.',
  });
  const cards = parseLibrary(data);
  if (!cards) throw new ShownError(`The server at ${server} gave an answer this app can't read.`);
  return cards;
}

/** A scope from whatever the window sent, or null if it isn't one. */
export function parseScope(value: unknown): LibraryScope | null {
  if (!isObject(value)) return null;
  const tab = value.tabId;
  if (tab === null) {
    if (value.query === undefined) return { tabId: null };
    const query = typeof value.query === 'string' ? value.query.trim() : '';
    return query !== '' && query.length <= MAX_QUERY ? { tabId: null, query } : null;
  }
  // The server's tab search is a different call, and a tab is searched in the window, so the two never go together.
  if (value.query !== undefined) return null;
  return typeof tab === 'number' && Number.isSafeInteger(tab) && tab > 0 ? { tabId: tab } : null;
}
