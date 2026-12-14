// What the server said about a comic on this PC, shown read-only, and what is offered at the end of a comic read from this PC
// (v2.12 Item 7, step 3: boards 31 and 32).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { ShownError } from '../../electron_shared/server-request.ts';
import { DeviceStore } from '../src/main/library/device-store.ts';
import { buildCard } from '../src/main/library/local-files.ts';
import type { Lookups } from '../src/main/library/local-files.ts';
import { MatchService } from '../src/main/library/matching.ts';
import type { ListedComic } from '../src/main/library/matching.ts';
import { findNextIssue, nextCopyOnPc, NEXT_WAITS_MS } from '../src/main/library/next-issue.ts';
import type { CopyOnPc, NextLookup, Reading } from '../src/main/library/next-issue.ts';
import type { IssueInfo } from '../src/main/server/issues.ts';
import type { MatchReply } from '../src/main/server/match.ts';
import { asOfWords, serverRows } from '../src/renderer/src/local/localfiles.ts';
import type { FromServer, ServerComic } from '../src/shared/types.ts';

const print = (n: number) => n.toString(16).padStart(64, '0');
const comic = (issueId: number, over: Partial<ServerComic> = {}): ServerComic => ({
  issueId, series: 'Saltmarsh', number: '2', title: null, publisher: 'Fenwick Press', year: 2023, pageCount: 24, favourite: false, rating: null,
  queued: false, flagged: false, readStatus: 'unread', currentPage: 0, lastReadAt: null, ...over,
});

// --- the rows of the box ---

const from = (over: Partial<FromServer> = {}): FromServer => ({
  series: 'Saltmarsh', number: '2', publisher: 'Fenwick Press', year: 2023, favourite: true, rating: 4, queued: true, checkedAt: null, stale: false, ...over,
});

test('the box says series, issue, publisher, year, favourite, rating and queue, in the words of board 31', () => {
  assert.deepEqual(serverRows(from()).map((r) => [r.label, r.value, r.kind]), [
    ['Series', 'Saltmarsh', 'text'], ['Issue', '#2', 'text'], ['Publisher', 'Fenwick Press', 'text'], ['Year', '2023', 'text'],
    ['Favourite', 'Yes', 'favourite'], ['Your rating', '4', 'stars'], ['Reading queue', 'In your queue', 'text'],
  ]);
  assert.deepEqual(serverRows(from({ favourite: false, rating: null, queued: false })).slice(4).map((r) => [r.value, r.kind]), [
    ['No', 'text'], ['Not rated', 'muted'], ['Not in your queue', 'text'],
  ]);
});

test('a row the server has no value for is left out; favourite, rating and queue are always said', () => {
  const rows = serverRows(from({ series: null, number: ' ', publisher: null, year: null }));
  assert.deepEqual(rows.map((r) => r.label), ['Favourite', 'Your rating', 'Reading queue']);
  assert.equal(serverRows(from({ number: '#7' }))[1].value, '#7', 'one # only');
});

test('"As of" is the date and the time of the last check, or nothing if it was not kept', () => {
  assert.equal(asOfWords(new Date(2026, 11, 12, 14, 52).getTime()), 'As of 12 Dec, 14:52');
  assert.equal(asOfWords(new Date(2026, 0, 3, 7, 5).getTime()), 'As of 3 Jan, 07:05');
  assert.equal(asOfWords(null), null);
});

// --- the card carries what the server said ---

const lookups = (over: Partial<Lookups> = {}): Lookups => ({
  details: () => ({ location: '/c/a.cbz', size: 10, stamp: 5, pageCount: 24, fingerprint: print(1), coverPath: '/x.png' }),
  comic: () => null, match: () => undefined, issue: () => null, checkedAt: () => null, unreachable: () => false, unreadable: () => undefined, missing: () => false, ...over,
});
const entry = { location: '/c/a.cbz', name: 'a.cbz', folder: '/c', path: '', size: 10, modified: 5, opened: false };
const cover = (fp: string) => `dgb-local://covers/${fp}`;

test('a matched card carries the server\'s details, when they were said and whether the server was reachable; others carry none', () => {
  const issue = comic(5, { favourite: true, rating: 3, queued: true });
  const matched = buildCard(entry, lookups({ match: () => 5, issue: () => issue, checkedAt: (id) => (id === 5 ? 1234 : null), unreachable: () => true }), cover);
  assert.deepEqual(matched.fromServer, { series: 'Saltmarsh', number: '2', publisher: 'Fenwick Press', year: 2023, favourite: true, rating: 3, queued: true, checkedAt: 1234, stale: true });
  assert.equal(buildCard(entry, lookups({ match: () => null }), cover).fromServer, null, 'Device only');
  assert.equal(buildCard(entry, lookups(), cover).fromServer, null, 'Not checked yet');
  assert.equal(buildCard(entry, lookups({ missing: () => true, match: () => 5, issue: () => issue }), cover).fromServer, null, 'gone');
});

// --- when the server was asked, and whether it could be reached ---

const listed = (...prints: string[]): ListedComic[] => prints.map((fingerprint, i) => ({ fingerprint, name: `c${i}.cbz`, location: `/c/c${i}.cbz`, pageCount: 24 }));

function service(reply: () => MatchReply | Error) {
  const store = new DeviceStore(':memory:');
  const state = { now: 5_000 };
  let changes = 0;
  const svc = new MatchService({
    store,
    getServer: () => 'http://s:9800',
    listed: () => listed(print(1)),
    onChanged: () => changes++,
    hasWaiting: () => false,
    queuePlace: () => {},
    dropWaiting: () => {},
    now: () => state.now,
    ask: async () => {
      const answer = reply();
      if (answer instanceof Error) throw answer;
      return answer;
    },
    retryMs: 0,
  });
  return { store, state, svc, changes: () => changes };
}
const matchedReply = (issue: ServerComic): MatchReply => ({ files: new Map([[print(1), issue.issueId]]), issues: [issue], complete: true });

test('each answer is dated: the time is kept apart from the details, so a check that changes nothing says nothing changed', async () => {
  const ctx = service(() => matchedReply(comic(5)));
  assert.equal(await ctx.svc.checkAll(), true);
  assert.equal(ctx.store.checkedAt(5), 5_000);
  ctx.state.now = 9_000;
  assert.equal(await ctx.svc.checkAll(), false);
  assert.equal(ctx.store.checkedAt(5), 9_000, 'but the time moves on');
  assert.deepEqual([...ctx.store.checkedTimes()], [[5, 9_000]]);
  assert.equal(ctx.changes(), 1);
});

test('a server that can\'t be reached marks what was kept as possibly old, and the page is told; the next answer clears it', async () => {
  let down = false;
  const ctx = service(() => (down ? new Error('down') : matchedReply(comic(5))));
  await ctx.svc.checkAll();
  assert.equal(ctx.svc.unreachable, false);
  down = true;
  assert.equal(await ctx.svc.checkAll(), true, 'the page has to redraw the amber line');
  assert.equal(ctx.svc.unreachable, true);
  assert.equal(ctx.store.matchAnswer(print(1)), 5, 'what was said stays');
  assert.equal(ctx.store.checkedAt(5), 5_000, 'with the time it was said');
  assert.equal(await ctx.svc.checkAll(), false, 'still down: nothing new to say');
  down = false;
  assert.equal(await ctx.svc.checkAll(), true);
  assert.equal(ctx.svc.unreachable, false);
});

test('the times of issues no comic is linked to any more are dropped, and a changed server drops them all', async () => {
  const ctx = service(() => matchedReply(comic(5)));
  await ctx.svc.checkAll();
  ctx.store.markChecked([99], 1);
  ctx.store.saveMatches(new Map([[print(1), null]]), [], new Map());
  assert.deepEqual([...ctx.store.checkedTimes()], [], 'nothing links to 5 or 99');
  ctx.store.saveMatches(new Map([[print(1), 5]]), [], new Map([[5, JSON.stringify(comic(5))]]));
  ctx.store.markChecked([5], 7);
  ctx.store.forgetMatches();
  assert.equal(ctx.store.checkedAt(5), null);
});

// --- the next issue at the end of a comic read from this PC ---

const copy = (issueId: number, number: string | null, over: Partial<CopyOnPc> = {}): CopyOnPc => ({
  location: `/c/Neon Harbour ${issueId}.cbz`, title: `Neon Harbour #${number}`, issueId, series: 'Neon Harbour', number, ...over,
});
const reading: Reading = { issueId: 3, location: '/c/Neon Harbour 3.cbz', series: 'Neon Harbour', number: '3' };

test('with no server, the next copy is the next higher number of the same series; another series, lower numbers, the same issue and non-numbers are passed over', () => {
  const copies = [
    copy(7, '7'), copy(4, '4'), copy(2, '2'), copy(3, '3'), copy(9, '5', { series: 'Other Series' }), copy(10, null), copy(11, 'Annual'),
  ];
  assert.deepEqual(nextCopyOnPc(reading, copies), { source: 'pc', location: '/c/Neon Harbour 4.cbz', label: 'Neon Harbour #4' });
  assert.equal(nextCopyOnPc(reading, [copy(2, '2'), copy(3, '3')]), null, 'the last one on this PC');
  assert.equal(nextCopyOnPc({ ...reading, number: null }, copies), null, 'a comic with no number has no next');
  assert.equal(nextCopyOnPc({ ...reading, series: null }, copies), null, 'nor one with no series');
});

test('the series is matched without regard to case; decimals count; two copies of a number give the first by location', () => {
  assert.equal(nextCopyOnPc({ ...reading, number: '3' }, [copy(4, '3.5', { series: 'NEON HARBOUR ' })])?.label, 'Neon Harbour #3.5');
  const twins = [copy(4, '4', { location: '/z/b.cbz' }), copy(5, '4', { location: '/a/a.cbz' })];
  assert.equal(nextCopyOnPc(reading, twins)?.source === 'pc' && (nextCopyOnPc(reading, twins) as { location: string }).location, '/a/a.cbz');
});

const info = (id: number, label: string, next: number | null): IssueInfo => ({ id, label, currentPage: 0, nextIssueId: next });
function lookup(over: Partial<NextLookup> & { issues?: Record<number, IssueInfo | Error> } = {}): NextLookup & { asked: [number, number][] } {
  const asked: [number, number][] = [];
  const issues = over.issues ?? { 3: info(3, 'Neon Harbour #3', 4), 4: info(4, 'Neon Harbour #4', 5) };
  return {
    server: 'http://s:9800',
    reading,
    copies: () => [copy(7, '7'), copy(4, '4')],
    fetchIssue: async (_server, id, timeoutMs) => {
      asked.push([id, timeoutMs]);
      const found = issues[id];
      if (!found) throw new ShownError("The server couldn't find that comic.", { status: 404 });
      if (found instanceof Error) throw found;
      return found;
    },
    ...over,
    asked,
  };
}

test('the server answering names the real next issue, whether or not it is on this PC, and gives it two seconds', async () => {
  const ctx = lookup();
  assert.deepEqual(await findNextIssue(ctx), { source: 'server', issue: 4, label: 'Neon Harbour #4' });
  assert.deepEqual(ctx.asked[0], [3, NEXT_WAITS_MS]);
  assert.equal(ctx.asked[1][0], 4);
  assert.ok(ctx.asked[1][1] <= NEXT_WAITS_MS && ctx.asked[1][1] >= 300, 'the rest of the time');
});

test('the server answering with no next issue means no prompt: it is the last of its series, and the copies here are not looked at', async () => {
  let looked = false;
  const ctx = lookup({ issues: { 3: info(3, 'Neon Harbour #3', null) }, copies: () => ((looked = true), [copy(4, '4')]) });
  assert.equal(await findNextIssue(ctx), null);
  assert.equal(looked, false);
});

test('a next issue whose name can\'t be had in time is still offered, unnamed', async () => {
  const ctx = lookup({ issues: { 3: info(3, 'Neon Harbour #3', 4), 4: new Error('slow') } });
  assert.deepEqual(await findNextIssue(ctx), { source: 'server', issue: 4, label: null });
});

test('a server that can\'t be reached, or answers with an error, offers the next copy on this PC instead', async () => {
  const ctx = lookup({ issues: { 3: new ShownError("The server at http://s:9800 didn't answer.") } });
  assert.deepEqual(await findNextIssue(ctx), { source: 'pc', location: '/c/Neon Harbour 4.cbz', label: 'Neon Harbour #4' });
  const broken = lookup({ issues: { 3: new ShownError('The server answered with an error (500).', { status: 500 }) } });
  assert.equal((await findNextIssue(broken))?.source, 'pc');
  const nothing = lookup({ issues: { 3: new Error('down') }, copies: () => [copy(2, '2')] });
  assert.equal(await findNextIssue(nothing), null, 'offline with no later copy: no prompt');
});

test('a server that no longer has the issue, a comic it hasn\'t matched, or no server at all, offers nothing', async () => {
  assert.equal(await findNextIssue(lookup({ issues: {} })), null);
  assert.equal(await findNextIssue(lookup({ reading: null })), null);
  assert.equal(await findNextIssue(lookup({ server: null })), null);
  assert.equal(await findNextIssue(lookup({ issues: { 3: new Error('down') }, copies: () => { throw new Error('no library'); } })), null);
});
