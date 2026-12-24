// A series with its issues (GET /api/series/{id}) and one issue (GET /api/issue/{id}), for the Series and Issue screens.
// Read field by field, like the library, so one odd value never blanks the page.
import { ShownError } from '../../../../electron_shared/server-request.ts';
import type { Credit, FieldScope, IssueDetail, ReadStatus, SeriesDetail, SeriesIssue } from '../../shared/types.ts';
import { getJson } from './api.ts';
import { coverAddress, fieldQuery } from './library.ts';

const isObject = (value: unknown): value is Record<string, unknown> => typeof value === 'object' && value !== null;
const text = (value: unknown): string | null => (typeof value === 'string' && value.trim() !== '' ? value : null);
const whole = (value: unknown): number | null => (typeof value === 'number' && Number.isSafeInteger(value) ? value : null);
const words = (value: unknown): string[] => (Array.isArray(value) ? value.filter((v): v is string => typeof v === 'string' && v !== '') : []);
const status = (value: unknown): ReadStatus => (value === 'read' || value === 'reading' ? value : 'unread');
const rating = (value: unknown): number | null => {
  const n = whole(value);
  return n !== null && n >= 1 && n <= 5 ? n : null;
};
const position = (value: unknown): number => {
  const n = whole(value);
  return n !== null && n > 0 ? n : 0;
};
const link = (value: unknown): number | null => {
  const n = whole(value);
  return n !== null && n > 0 ? n : null;
};

export function toSeriesIssue(raw: unknown): SeriesIssue | null {
  if (!isObject(raw)) return null;
  const id = whole(raw.id);
  if (id === null || id <= 0) return null;
  const added = typeof raw.date_added === 'string' ? Date.parse(raw.date_added) : NaN;
  return {
    id,
    number: text(raw.number),
    title: text(raw.title),
    year: whole(raw.year),
    month: whole(raw.month),
    pageCount: whole(raw.page_count),
    summary: text(raw.summary),
    cover: coverAddress(raw.cover_path),
    readStatus: status(raw.read_status),
    currentPage: position(raw.current_page),
    missing: raw.missing === true,
    favourite: raw.favorites === true,
    flagged: raw.flagged_for_review === true,
    rating: rating(raw.personal_rating),
    genres: words(raw.genres),
    format: text(raw.format),
    blackAndWhite: raw.black_and_white === true,
    ageRating: text(raw.age_rating),
    writer: text(raw.writer),
    publisher: text(raw.publisher),
    addedAt: Number.isNaN(added) ? 0 : added,
  };
}

export function parseSeries(data: unknown): SeriesDetail | null {
  if (!isObject(data) || !Array.isArray(data.issues)) return null;
  const name = text(data.series);
  if (name === null) return null;
  return {
    name,
    publisher: text(data.publisher),
    year: whole(data.year),
    formatGroup: text(data.format_group) ?? 'Series',
    cover: coverAddress(data.cover_path),
    genres: words(data.genres),
    issues: data.issues.flatMap((raw) => {
      const issue = toSeriesIssue(raw);
      return issue ? [issue] : [];
    }),
  };
}

const credits = (value: unknown): Credit[] =>
  Array.isArray(value) ? value.flatMap((c) => (isObject(c) && text(c.name) ? [{ id: whole(c.person_id), name: text(c.name) as string }] : [])) : [];

/** The people listed, or the file's own words where the issue hasn't been matched to any yet. */
const creditsOr = (list: unknown, plain: unknown): Credit[] => {
  const people = credits(list);
  const words = text(plain);
  return people.length > 0 || !words ? people : [{ id: null, name: words }];
};

export function parseIssueDetail(data: unknown): IssueDetail | null {
  if (!isObject(data)) return null;
  const id = whole(data.id);
  if (id === null || id <= 0) return null;
  const series = text(data.series);
  if (series === null) return null;
  return {
    id,
    series,
    number: text(data.number),
    title: text(data.title),
    year: whole(data.year),
    publisher: text(data.publisher),
    language: text(data.language),
    format: text(data.format),
    formatGroup: text(data.format_group) ?? 'Series',
    summary: text(data.summary),
    writers: creditsOr(data.writers, data.writer),
    pencillers: creditsOr(data.pencillers, data.penciller),
    count: whole(data.count),
    genres: words(data.genres),
    ageRating: text(data.age_rating),
    pageCount: whole(data.page_count),
    cover: coverAddress(data.cover_path),
    readStatus: status(data.read_status),
    currentPage: position(data.current_page),
    favourite: data.favorites === true,
    flagged: data.flagged_for_review === true,
    queued: data.queued_for_reading === true,
    rating: rating(data.personal_rating),
    missing: data.missing === true,
    prevIssueId: link(data.prev_issue_id),
    nextIssueId: link(data.next_issue_id),
  };
}

/** A series; with a scope, only its issues that match it (a series opened from a "view all" page). */
export async function fetchSeries(server: string, anchorId: number, scope?: FieldScope): Promise<SeriesDetail> {
  const data = await getJson(server, `/api/series/${anchorId}${scope ? `?${fieldQuery(scope)}` : ''}`, { timeoutMs: 30_000, notFound: "The server couldn't find that series." });
  const series = parseSeries(data);
  if (!series) throw new ShownError(`The server at ${server} gave an answer this app can't read.`);
  return series;
}

export async function fetchIssueDetail(server: string, id: number): Promise<IssueDetail> {
  const data = await getJson(server, `/api/issue/${id}`, { notFound: "The server couldn't find that comic." });
  const issue = parseIssueDetail(data);
  if (!issue) throw new ShownError(`The server at ${server} gave an answer this app can't read.`);
  return issue;
}
