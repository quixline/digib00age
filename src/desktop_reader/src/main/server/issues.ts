// What the reader asks the server about an issue it is about to open: its name, the page it was left at
// and the issue that follows it (GET /api/issue/{id}).
import { readJson, serverRequest, ShownError } from '../../../../electron_shared/server-request.ts';

export interface IssueInfo {
  id: number;
  /** "Neon Harbour #3", or just the series if it has no number. */
  label: string;
  /** Where the server has the reader up to, counting from 0. */
  currentPage: number;
  nextIssueId: number | null;
}

const TIMEOUT_MS = 10_000;

/** An issue's name as the mobile app says it: the series and the number, "Neon Harbour #3". */
export function issueLabel(series: unknown, number: unknown, title: unknown, id: number): string {
  const name = (value: unknown) => (typeof value === 'string' && value.trim() !== '' ? value.trim() : null);
  const base = name(series) ?? name(title) ?? `Issue ${id}`;
  const num = name(number) ?? (typeof number === 'number' ? String(number) : null);
  return num ? `${base} #${num}` : base;
}

/** The server's answer for an issue, waiting at most [timeoutMs]. Throws a [ShownError] fit to show as it is. */
export async function fetchIssue(server: string, id: number, timeoutMs = TIMEOUT_MS): Promise<IssueInfo> {
  const response = await serverRequest(server, `/api/issue/${id}`, AbortSignal.timeout(timeoutMs), "The server couldn't find that comic.");
  const data: Record<string, unknown> | null = await readJson(response).catch(() => null);
  if (!data || typeof data !== 'object') throw new ShownError(`The server at ${server} gave an answer this app can't read.`);
  const page = data.current_page;
  const next = data.next_issue_id;
  return {
    id,
    label: issueLabel(data.series, data.number, data.title, id),
    currentPage: typeof page === 'number' && Number.isSafeInteger(page) && page > 0 ? page : 0,
    nextIssueId: typeof next === 'number' && Number.isSafeInteger(next) && next > 0 ? next : null,
  };
}
