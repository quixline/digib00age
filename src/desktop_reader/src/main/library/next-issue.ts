// What is offered when the last page of a comic read from this PC is passed (v2.12 Item 7 step 3, board 32). A comic the server has
// is asked about: the server names the real next issue (streamed, as the server library's Read button does). If it can't be
// reached, the next higher number of the same series among the comics on this PC that the server has is offered instead, and
// it is read from this PC. A comic the server hasn't matched has no next issue.
import { ShownError } from '../../../../electron_shared/server-request.ts';
import type { NextOffer } from '../../shared/types.ts';
import type { IssueInfo } from '../server/issues.ts';

/** How long the server has to answer before the next copy on this PC is offered. */
export const NEXT_WAITS_MS = 2000;
/** Least time left for naming the next issue once the server has said which it is. */
const LABEL_LEAST_MS = 300;

/** A comic on this PC that the server has. */
export interface CopyOnPc {
  location: string;
  /** What it is called: "Neon Harbour #4". */
  title: string;
  issueId: number;
  series: string | null;
  number: string | null;
}

/** The comic being read, as the server knows it. */
export interface Reading {
  issueId: number;
  location: string;
  series: string | null;
  number: string | null;
}

export interface NextLookup {
  /** The saved server, or null. */
  server: string | null;
  /** The comic being read, if the server has it. Null: no next issue is offered. */
  reading: Reading | null;
  /** Every comic on this PC the server has. Only asked for when the server can't be reached. */
  copies(): CopyOnPc[];
  fetchIssue(server: string, id: number, timeoutMs: number): Promise<IssueInfo>;
  waitMs?: number;
  now?: () => number;
}

const sameSeries = (a: string | null, b: string | null): boolean => !!a && !!b && a.trim().toLowerCase() === b.trim().toLowerCase();

/** An issue number as a number ("4", "12.5"), or null if it isn't one. */
function numeric(value: string | null): number | null {
  const text = value?.trim().replace(/^#/, '') ?? '';
  if (text === '') return null;
  const n = Number(text);
  return Number.isFinite(n) ? n : null;
}

/** The next higher number of the same series among [copies], or null. Two copies of one number: the first by location. */
export function nextCopyOnPc(reading: Reading, copies: readonly CopyOnPc[]): NextOffer | null {
  const at = numeric(reading.number);
  if (at === null) return null;
  let best: { copy: CopyOnPc; n: number } | null = null;
  for (const copy of copies) {
    if (copy.issueId === reading.issueId || copy.location === reading.location || !sameSeries(copy.series, reading.series)) continue;
    const n = numeric(copy.number);
    if (n === null || n <= at) continue;
    if (!best || n < best.n || (n === best.n && copy.location < best.copy.location)) best = { copy, n };
  }
  return best ? { source: 'pc', location: best.copy.location, label: best.copy.title } : null;
}

/** The offer for the comic being read, or null for none. Never throws. */
export async function findNextIssue(lookup: NextLookup): Promise<NextOffer | null> {
  const { server, reading } = lookup;
  if (!server || !reading) return null;
  const now = lookup.now ?? Date.now;
  const wait = lookup.waitMs ?? NEXT_WAITS_MS;
  const deadline = now() + wait;
  try {
    const info = await lookup.fetchIssue(server, reading.issueId, wait);
    // The server answered and there is none after this one: the last of its series.
    if (info.nextIssueId === null) return null;
    const label = await lookup.fetchIssue(server, info.nextIssueId, Math.max(deadline - now(), LABEL_LEAST_MS)).then((next) => next.label, () => null);
    return { source: 'server', issue: info.nextIssueId, label };
  } catch (error) {
    // The server answered that it has no such comic any more: there is nothing to go on to.
    if (error instanceof ShownError && error.status === 404) return null;
  }
  try {
    return nextCopyOnPc(reading, lookup.copies());
  } catch {
    return null;
  }
}
