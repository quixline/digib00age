// Asking the server which of its comics the files on this PC are (POST /api/match), by the fingerprint of their pages.
// Read field by field, like the rest of the server's answers, so one odd value never blanks the page.
import { readJson, ShownError, serverRequest } from '../../../../electron_shared/server-request.ts';
import type { ReadStatus, ServerComic } from '../../shared/types.ts';

/** The most fingerprints the server takes in one call. */
export const MATCH_BATCH = 500;
const TIMEOUT_MS = 15_000;

export interface MatchReply {
  /** Fingerprint to issue id: matches only. */
  files: Map<string, number>;
  /** The issues those files are. */
  issues: ServerComic[];
  /** False while the server hasn't fingerprinted every comic yet, so a file with no match may only be one it hasn't reached. */
  complete: boolean;
}

const isObject = (value: unknown): value is Record<string, unknown> => typeof value === 'object' && value !== null;
const whole = (value: unknown): number | null => (typeof value === 'number' && Number.isSafeInteger(value) ? value : null);
const text = (value: unknown): string | null => {
  if (typeof value === 'number' && Number.isFinite(value)) return String(value);
  return typeof value === 'string' && value.trim() !== '' ? value : null;
};

/** One issue as the server describes it, or null if it has no usable id. */
export function parseServerComic(raw: unknown): ServerComic | null {
  if (!isObject(raw)) return null;
  const issueId = whole(raw.issue_id);
  if (issueId === null || issueId <= 0) return null;
  const rating = whole(raw.personal_rating);
  const page = whole(raw.current_page);
  const status: ReadStatus = raw.read_status === 'read' || raw.read_status === 'reading' ? raw.read_status : 'unread';
  return {
    issueId,
    series: text(raw.series),
    number: text(raw.number),
    title: text(raw.title),
    publisher: text(raw.publisher),
    year: whole(raw.year),
    pageCount: whole(raw.page_count),
    favourite: raw.favorites === true,
    rating: rating !== null && rating >= 1 && rating <= 5 ? rating : null,
    queued: raw.queued_for_reading === true,
    flagged: raw.flagged_for_review === true,
    readStatus: status,
    currentPage: page !== null && page > 0 ? page : 0,
    lastReadAt: text(raw.last_read_at),
  };
}

/** The reply as the app uses it, or null if the server didn't send what `/match` sends. */
export function parseMatchReply(data: unknown): MatchReply | null {
  if (!isObject(data) || !isObject(data.files) || !Array.isArray(data.issues) || typeof data.complete !== 'boolean') return null;
  const files = new Map<string, number>();
  for (const [fingerprint, id] of Object.entries(data.files)) {
    const issue = whole(id);
    if (issue !== null && issue > 0) files.set(fingerprint, issue);
  }
  const issues = data.issues.map(parseServerComic).filter((c): c is ServerComic => c !== null);
  return { files, issues, complete: data.complete };
}

/**
 * Asks about up to [MATCH_BATCH] fingerprints. Null if the server has no `/match` (an older one), which means "can't say", not
 * "broken". Throws a [ShownError] if the server can't be reached or answers with something that isn't a reply.
 */
export async function askMatch(server: string, fingerprints: readonly string[], timeoutMs = TIMEOUT_MS): Promise<MatchReply | null> {
  try {
    const response = await serverRequest(server, '/api/match', AbortSignal.timeout(timeoutMs), 'The server has no matching.', {
      method: 'POST',
      json: { fingerprints, issue_ids: [] },
    });
    let data: unknown;
    try {
      data = await readJson(response);
    } catch {
      throw new ShownError(`The server at ${server} gave an answer this app can't read.`);
    }
    const reply = parseMatchReply(data);
    if (!reply) throw new ShownError(`The server at ${server} gave an answer this app can't read.`);
    return reply;
  } catch (error) {
    if (error instanceof ShownError && error.status === 404) return null;
    throw error;
  }
}
