// Asking the server which of this PC's comics it has, and keeping the answers (v2.12 Item 7, step 1).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import { DeviceStore } from '../src/main/library/device-store.ts';
import { buildCard, matchedTitle } from '../src/main/library/local-files.ts';
import type { Lookups } from '../src/main/library/local-files.ts';
import { MatchService, parseSavedComic } from '../src/main/library/matching.ts';
import type { ListedComic } from '../src/main/library/matching.ts';
import type { DeviceComic } from '../src/main/library/device-store.ts';
import { askMatch, MATCH_BATCH, parseMatchReply, parseServerComic } from '../src/main/server/match.ts';
import type { MatchReply } from '../src/main/server/match.ts';
import type { ServerComic } from '../src/shared/types.ts';

const print = (n: number) => n.toString(16).padStart(64, '0');
const listed = (...prints: string[]): ListedComic[] => prints.map((fingerprint, i) => ({ fingerprint, name: `c${i}.cbz`, location: `/c/c${i}.cbz`, pageCount: 24 }));
const comic = (issueId: number, over: Partial<ServerComic> = {}): ServerComic => ({
  issueId, series: `Series ${issueId}`, number: '1', title: null, publisher: 'Acme', year: 2020, pageCount: 24, favourite: false, rating: null,
  queued: false, flagged: false, readStatus: 'unread', currentPage: 0, lastReadAt: null, ...over,
});

// --- reading the server's reply ---

test('an issue is read field by field: odd values become gaps, not failures', () => {
  assert.equal(parseServerComic({ series: 'x' }), null, 'no id, no issue');
  assert.equal(parseServerComic({ issue_id: 0 }), null);
  assert.deepEqual(
    parseServerComic({
      issue_id: 7, series: 'Saltmarsh', number: 12, title: '', publisher: 'Acme', year: 2019, page_count: 24, favorites: true, personal_rating: 9,
      queued_for_reading: true, flagged_for_review: 'yes', read_status: 'reading', current_page: -3, last_read_at: '2026-12-01T10:00:00+00:00',
    }),
    {
      issueId: 7, series: 'Saltmarsh', number: '12', title: null, publisher: 'Acme', year: 2019, pageCount: 24, favourite: true, rating: null,
      queued: true, flagged: false, readStatus: 'reading', currentPage: 0, lastReadAt: '2026-12-01T10:00:00+00:00',
    },
  );
});

test('a reply needs files, issues and complete; matches with a bad id are left out', () => {
  assert.equal(parseMatchReply({ files: {}, issues: [] }), null);
  assert.equal(parseMatchReply('no'), null);
  const reply = parseMatchReply({ files: { a: 3, b: 'x', c: -1 }, issues: [{ issue_id: 3 }, { nope: 1 }], complete: false })!;
  assert.deepEqual([...reply.files], [['a', 3]]);
  assert.deepEqual(reply.issues.map((i) => i.issueId), [3]);
  assert.equal(reply.complete, false);
});

test('askMatch posts the fingerprints to /api/match; an older server without it gives null; garbage is an error', async () => {
  const seen: unknown[] = [];
  let mode: 'ok' | 'none' | 'junk' = 'ok';
  const server = createServer((request, response) => {
    let raw = '';
    request.on('data', (chunk) => (raw += chunk));
    request.on('end', () => {
      if (mode === 'none') return void response.writeHead(404).end();
      if (mode === 'junk') return void response.writeHead(200, { 'Content-Type': 'application/json' }).end('{"hello":1}');
      seen.push([request.method, request.url, JSON.parse(raw)]);
      response.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify({ files: { [print(1)]: 5 }, issues: [{ issue_id: 5, series: 'S' }], complete: true }));
    });
  });
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const origin = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  try {
    const reply = await askMatch(origin, [print(1), print(2)]);
    assert.deepEqual(seen, [['POST', '/api/match', { fingerprints: [print(1), print(2)], issue_ids: [] }]]);
    assert.deepEqual([...reply!.files], [[print(1), 5]]);
    mode = 'none';
    assert.equal(await askMatch(origin, [print(1)]), null);
    mode = 'junk';
    await assert.rejects(askMatch(origin, [print(1)]), /can't read/);
  } finally {
    server.closeAllConnections();
    server.close();
  }
});

// --- what is kept ---

test('saved answers keep an id, a "not in the library", and drop details nothing points at', () => {
  const store = new DeviceStore(':memory:');
  store.saveMatches(new Map([[print(1), 5], [print(2), null]]), [], new Map([[5, JSON.stringify(comic(5))], [9, '{}']]));
  assert.deepEqual([...store.matchAnswers()], [[print(1), 5], [print(2), null]]);
  assert.equal(store.matchAnswer(print(2)), null);
  assert.equal(store.matchAnswer(print(3)), undefined);
  assert.deepEqual([...store.serverIssues().keys()], [5], 'issue 9 is not pointed at, so it goes');
  assert.equal(parseSavedComic(store.serverIssue(5)!)?.issueId, 5);
  // The server hasn't looked at everything: an answer given before is no longer one.
  store.saveMatches(new Map(), [print(2)], new Map());
  assert.equal(store.matchAnswer(print(2)), undefined);
  store.forgetMatches();
  assert.equal(store.matchAnswers().size + store.serverIssues().size, 0);
  assert.equal(store.matchServer(), null);
  store.setMatchServer('http://a:9800');
  assert.equal(store.matchServer(), 'http://a:9800');
  assert.equal(parseSavedComic('not json'), null);
});

// --- the service ---

function setup(options: { server?: string | null; listed?: ListedComic[]; replies?: (fingerprints: readonly string[]) => MatchReply | null | Error; retryMs?: number; offline?: () => boolean } = {}) {
  const store = new DeviceStore(':memory:');
  const state = { now: 1_000_000, server: options.server === undefined ? 'http://s:9800' : options.server, listed: options.listed ?? listed(print(1), print(2), print(3)) };
  const asked: (readonly string[])[] = [];
  const queued: { comic: DeviceComic; issue: number }[] = [];
  const dropped: [string, number][] = [];
  const waiting = new Set<string>();
  let changes = 0;
  const reply = options.replies ?? ((fps) => ({ files: new Map(fps.filter((f) => f === print(1)).map((f) => [f, 5])), issues: [comic(5)], complete: true }));
  const service = new MatchService({
    store,
    getServer: () => state.server,
    isOffline: options.offline,
    listed: () => state.listed,
    onChanged: () => changes++,
    hasWaiting: (fp) => waiting.has(fp),
    queuePlace: (c, issue) => queued.push({ comic: c, issue }),
    dropWaiting: (s, issue) => dropped.push([s, issue]),
    now: () => state.now,
    ask: async (_server, fps) => {
      asked.push(fps);
      const answer = reply(fps);
      if (answer instanceof Error) throw answer;
      return answer;
    },
    retryMs: options.retryMs ?? 0,
  });
  return { store, state, asked, service, queued, dropped, waiting, changes: () => changes };
}

test('what the server has is matched, the rest is "not in the library", and the page is told', async () => {
  const { store, service, asked, changes } = setup();
  assert.equal(await service.checkAll(), true);
  assert.deepEqual(asked, [[print(1), print(2), print(3)]]);
  assert.deepEqual([...store.matchAnswers()], [[print(1), 5], [print(2), null], [print(3), null]]);
  assert.equal(store.matchServer(), 'http://s:9800');
  assert.equal(changes(), 1);
  assert.equal(await service.checkAll(), false, 'nothing new: nothing changed');
  assert.equal(changes(), 1);
});

test('checking only the new asks about comics with no answer yet; checking all asks about every one', async () => {
  const { state, service, asked } = setup();
  await service.checkAll();
  state.listed = listed(print(1), print(2), print(4), print(4));
  await service.checkNew();
  assert.deepEqual(asked[1], [print(4)], 'a repeated fingerprint is asked once');
  await service.checkAll();
  assert.deepEqual(asked[2], [print(1), print(2), print(4)]);
});

test('a library of thousands is asked about 500 at a time', async () => {
  const many = listed(...Array.from({ length: 1201 }, (_, i) => print(i + 100)));
  const { service, asked, store } = setup({ listed: many });
  await service.checkAll();
  assert.deepEqual(asked.map((a) => a.length), [MATCH_BATCH, MATCH_BATCH, 201]);
  assert.equal(store.matchAnswers().size, 1201);
});

test('while the server is still fingerprinting, a file with no match stays "not checked yet", even if it had an answer', async () => {
  let complete = true;
  const { store, service } = setup({ replies: (fps) => ({ files: new Map(fps.filter((f) => f === print(1)).map((f) => [f, 5])), issues: [comic(5)], complete }) });
  await service.checkAll();
  assert.equal(store.matchAnswer(print(2)), null);
  complete = false;
  assert.equal(await service.checkAll(), true);
  assert.equal(store.matchAnswer(print(2)), undefined, 'the earlier "not in the library" is withdrawn');
  assert.equal(store.matchAnswer(print(1)), 5, 'a match is a match');
});

test('after an incomplete answer it asks again for the unanswered, then settles', async () => {
  let complete = false;
  const { store, service, asked } = setup({ retryMs: 5, replies: (fps) => ({ files: new Map(), issues: [], complete }) });
  await service.checkAll();
  assert.equal(store.matchAnswers().size, 0);
  complete = true;
  await new Promise((resolve) => setTimeout(resolve, 60));
  service.stop();
  assert.equal(asked.length >= 2, true);
  assert.equal(store.matchAnswers().size, 3);
});

test('a different server forgets what the last one said; no server forgets it and asks nothing', async () => {
  const { store, state, service, asked, changes } = setup();
  await service.checkAll();
  state.server = 'http://other:9800';
  await service.checkAll();
  assert.equal(store.matchServer(), 'http://other:9800');
  assert.equal(asked.length, 2, 'every comic was asked again');
  state.server = null;
  assert.equal(await service.checkAll(), true, 'the answers dropped are a change');
  assert.equal(asked.length, 2, 'nothing asked with no server');
  assert.equal(store.matchAnswers().size, 0);
  assert.equal(store.matchServer(), null);
  assert.ok(changes() >= 3);
});

test('gone offline (v2.18 Item 5), nothing is asked and the answers kept stay', async () => {
  let offline = false;
  const { store, service, asked } = setup({ offline: () => offline });
  await service.checkAll();
  assert.equal(asked.length, 1);
  const answers = store.matchAnswers().size;
  assert.ok(answers > 0);

  offline = true;
  assert.equal(await service.checkAll(), false);
  assert.equal(await service.confirm({ server: 'http://s:9800', issue: 5, fingerprint: print(2), page: 1, status: 'reading', updatedAt: '2026-12-24T00:00:00Z' }), 'unknown');
  assert.equal(asked.length, 1, 'nothing asked while offline');
  assert.equal(store.matchAnswers().size, answers);
  assert.equal(store.matchServer(), 'http://s:9800');
});

test('a server that is down, or has no matching, changes no answers and is tried again next time', async () => {
  let mode: 'down' | 'old' | 'ok' = 'down';
  const { store, service } = setup({ replies: (fps) => (mode === 'down' ? new Error('no') : mode === 'old' ? null : { files: new Map(), issues: [], complete: true }) });
  // Down: no answer changes, but the page is told so it can say the server can't be reached (tests/server-details.test.ts).
  assert.equal(await service.checkAll(), true);
  mode = 'old';
  assert.equal(await service.checkAll(), true, 'reachable again');
  assert.equal(await service.checkAll(), false);
  assert.equal(store.matchAnswers().size, 0);
  mode = 'ok';
  assert.equal(await service.checkAll(), true);
  assert.equal(store.matchAnswers().size, 3);
});

test('a check asked for while one runs is folded into a further pass, and an answer for a server since changed is not kept', async () => {
  const { store, state, service, asked } = setup({
    replies: (fps) => ({ files: new Map(fps.map((f) => [f, 5])), issues: [comic(5)], complete: true }),
  });
  const first = service.checkAll();
  const second = service.checkAll();
  await Promise.all([first, second]);
  assert.ok(asked.length <= 2);
  state.server = 'http://other:9800';
  await service.checkAll();
  assert.equal(store.matchServer(), 'http://other:9800');
});

test('coming back to the window asks about everything only every so often, and about the new ones at once', async () => {
  let now = 1_000_000;
  const store = new DeviceStore(':memory:');
  const asked: number[] = [];
  const state = { listed: listed(print(1)) };
  const service = new MatchService({
    store, getServer: () => 'http://s:9800', listed: () => state.listed, onChanged: () => {}, now: () => now, retryMs: 0,
    hasWaiting: () => false, queuePlace: () => {}, dropWaiting: () => {},
    ask: async (_s, fps) => (asked.push(fps.length), { files: new Map(), issues: [], complete: true }),
  });
  await service.checkAllIfStale(300_000);
  state.listed = listed(print(1), print(2));
  now += 1000;
  await service.checkAllIfStale(300_000);
  assert.deepEqual(asked, [1, 1], 'second time only the new one');
  now += 301_000;
  await service.checkAllIfStale(300_000);
  assert.deepEqual(asked, [1, 1, 2]);
});

// --- what the card says ---

const lookups = (over: Partial<Lookups> = {}): Lookups => ({
  details: () => ({ location: '/c/a.cbz', size: 10, stamp: 5, pageCount: 24, fingerprint: print(1), coverPath: '/x.png' }),
  comic: () => null, match: () => undefined, issue: () => null, checkedAt: () => null, unreachable: () => false, unreadable: () => undefined, missing: () => false, ...over,
});
const entry = { location: '/c/a.cbz', name: 'a file name.cbz', folder: '/c', path: '', size: 10, modified: 5, opened: false };
const cover = (fp: string) => `dgb-local://covers/${fp}`;

test('a card is Server + Device with the server\'s name once matched, Device only when not, Not checked yet before the server has said', () => {
  const none = buildCard(entry, lookups(), cover);
  assert.deepEqual([none.status, none.issueId, none.title], ['notChecked', null, 'a file name']);
  const matched = buildCard(entry, lookups({ match: () => 5, issue: () => comic(5, { series: 'Saltmarsh', number: '12' }) }), cover);
  assert.deepEqual([matched.status, matched.issueId, matched.title, matched.fileName], ['serverAndDevice', 5, 'Saltmarsh #12', 'a file name.cbz']);
  const alone = buildCard(entry, lookups({ match: () => null }), cover);
  assert.deepEqual([alone.status, alone.issueId, alone.title], ['deviceOnly', null, 'a file name']);
  const noDetails = buildCard(entry, lookups({ match: () => 5, issue: () => null }), cover);
  assert.equal(noDetails.status, 'notChecked', 'an answer without its details is not one yet');
});

test('a comic that can\'t be read, or is gone, or has no fingerprint, has no standing with the server', () => {
  const broken = buildCard(entry, lookups({ details: () => null, unreadable: () => 'damaged', match: () => 5, issue: () => comic(5) }), cover);
  assert.equal(broken.status, null);
  const gone = buildCard(entry, lookups({ missing: () => true, match: () => 5, issue: () => comic(5) }), cover);
  assert.deepEqual([gone.status, gone.issueId], [null, null]);
  const noPrint = buildCard(entry, lookups({ details: () => ({ location: '/c/a.cbz', size: 10, stamp: 5, pageCount: 0, fingerprint: null, coverPath: null }), match: () => 5, issue: () => comic(5) }), cover);
  assert.equal(noPrint.status, 'notChecked');
});

test('a matched comic is named for its series and number, or its series, or its title', () => {
  assert.equal(matchedTitle(comic(1, { series: ' Saltmarsh ', number: '3' })), 'Saltmarsh #3');
  assert.equal(matchedTitle(comic(1, { series: 'Saltmarsh', number: null })), 'Saltmarsh');
  assert.equal(matchedTitle(comic(1, { series: null, title: 'One-shot' })), 'One-shot');
  assert.equal(matchedTitle(comic(1, { series: null, title: null })), null);
});

// --- the place in a comic the server has (step 2) ---

const held = (fingerprint: string, over: Partial<DeviceComic> = {}): DeviceComic => ({
  fingerprint, name: 'c0.cbz', location: '/c/c0.cbz', pageCount: 24, currentPage: 0, status: 'unread', lastReadAt: null, ...over,
});
const salt = (over: Partial<ServerComic> = {}) => comic(5, over);
const answering = (issue: ServerComic) => (fps: readonly string[]): MatchReply => ({ files: new Map(fps.filter((f) => f === print(1)).map((f) => [f, issue.issueId])), issues: [issue], complete: true });

test('a comic never read on this PC takes the server\'s place when it is first matched, and keeps it in step', async () => {
  const server = salt({ readStatus: 'reading', currentPage: 9, lastReadAt: '2026-12-10T10:00:00+00:00' });
  const ctx = setup({ replies: answering(server) });
  await ctx.service.checkAll();
  assert.deepEqual(ctx.store.findComic(print(1)), held(print(1), { currentPage: 9, status: 'reading', lastReadAt: '2026-12-10T10:00:00+00:00' }));
  assert.equal(ctx.queued.length, 0, 'nothing to send');
  // The server's place moves on (read on the web): the PC follows, since nothing here is waiting to be sent.
  const reply = answering(salt({ readStatus: 'read', currentPage: 23, lastReadAt: '2026-12-11T10:00:00+00:00' }));
  const again = setup({ replies: reply });
  again.store.saveComic(held(print(1), { currentPage: 9, status: 'reading', lastReadAt: '2026-12-10T10:00:00+00:00' }));
  again.store.saveMatches(new Map([[print(1), 5]]), [], new Map([[5, JSON.stringify(salt())]]));
  again.store.setMatchServer('http://s:9800');
  await again.service.checkAll();
  assert.deepEqual([again.store.findComic(print(1))?.currentPage, again.store.findComic(print(1))?.status], [23, 'read']);
});

test('a comic that has never been read anywhere has no place to keep', async () => {
  const ctx = setup({ replies: answering(salt()) });
  await ctx.service.checkAll();
  assert.equal(ctx.store.findComic(print(1)), null);
});

test('a place read on this PC before the match is sent with the time it was read, so the newest reading wins', async () => {
  const ctx = setup({ replies: answering(salt({ readStatus: 'reading', currentPage: 3, lastReadAt: '2026-12-01T10:00:00+00:00' })) });
  const mine = held(print(1), { currentPage: 12, status: 'reading', lastReadAt: '2026-12-09T10:00:00.000Z' });
  ctx.store.saveComic(mine);
  await ctx.service.checkAll();
  assert.deepEqual(ctx.queued, [{ comic: mine, issue: 5 }]);
  assert.equal(ctx.store.findComic(print(1))?.currentPage, 12, 'not overwritten while it is waiting for the server to say');
  // Already linked: a later check doesn't send it again.
  ctx.queued.length = 0;
  await ctx.service.checkAll();
  assert.equal(ctx.queued.length, 0);
});

test('a place waiting to be sent is never overwritten by the server\'s; nor is one turned while the question was out', async () => {
  const server = salt({ readStatus: 'read', currentPage: 23, lastReadAt: '2026-12-11T10:00:00+00:00' });
  const ctx = setup({ replies: answering(server) });
  ctx.store.saveMatches(new Map([[print(1), 5]]), [], new Map([[5, JSON.stringify(salt())]]));
  ctx.store.setMatchServer('http://s:9800');
  ctx.store.saveComic(held(print(1), { currentPage: 4, status: 'reading', lastReadAt: '2026-12-11T11:00:00.000Z' }));
  ctx.waiting.add(print(1));
  await ctx.service.checkAll();
  assert.equal(ctx.store.findComic(print(1))?.currentPage, 4);
  ctx.waiting.clear();
  // A page turned after the question was asked: the answer is older than the place.
  const late = setup({
    replies: (fps) => {
      late.service.placeTurned(print(1));
      late.state.now += 10;
      return answering(server)(fps);
    },
  });
  late.store.saveMatches(new Map([[print(1), 5]]), [], new Map([[5, JSON.stringify(salt())]]));
  late.store.setMatchServer('http://s:9800');
  late.store.saveComic(held(print(1), { currentPage: 4, status: 'reading', lastReadAt: '2026-12-11T11:00:00.000Z' }));
  await late.service.checkAll();
  assert.equal(late.store.findComic(print(1))?.currentPage, 4);
});

test('the server\'s newer place, handed back when a place is sent, is taken; the place is clamped to the comic\'s pages', async () => {
  const ctx = setup();
  const mine = held(print(1), { currentPage: 2, status: 'reading', lastReadAt: '2026-12-01T10:00:00.000Z' });
  ctx.store.saveComic(mine);
  let told = 0;
  ctx.service = ctx.service; // (the service reports through onChanged)
  const place = { server: 'http://s:9800', issue: 5, fingerprint: print(1), page: 2, status: 'reading' as const, updatedAt: mine.lastReadAt! };
  ctx.service.adoptServerPlace(place, { status: 'reading', page: 99, lastReadAt: '2026-12-05T10:00:00+00:00' });
  const now = ctx.store.findComic(print(1))!;
  assert.deepEqual([now.currentPage, now.lastReadAt], [23, '2026-12-05T10:00:00+00:00']);
  assert.ok(ctx.changes() >= 1 && told === 0);
});

test('a link that is lost drops what was waiting for it; a file that is another issue now is linked to that one', async () => {
  const ctx = setup({ listed: listed(print(1)), replies: answering(salt()) });
  await ctx.service.checkAll();
  ctx.store.saveComic(held(print(1), { currentPage: 4, status: 'reading', lastReadAt: '2026-12-11T11:00:00.000Z' }));
  ctx.queued.length = 0;
  // Now the server has no such file.
  const gone = setup({ listed: listed(print(1)), replies: (fps) => ({ files: new Map(), issues: [], complete: true }) });
  gone.store.saveMatches(new Map([[print(1), 5]]), [], new Map([[5, JSON.stringify(salt())]]));
  gone.store.setMatchServer('http://s:9800');
  await gone.service.checkAll();
  assert.deepEqual(gone.dropped, [['http://s:9800', 5]]);
  assert.equal(gone.store.matchAnswer(print(1)), null);
  // Or it is issue 8 now.
  const moved = setup({ listed: listed(print(1)), replies: answering(comic(8)) });
  moved.store.saveMatches(new Map([[print(1), 5]]), [], new Map([[5, JSON.stringify(salt())]]));
  moved.store.setMatchServer('http://s:9800');
  moved.store.saveComic(held(print(1), { currentPage: 4, status: 'reading', lastReadAt: '2026-12-11T11:00:00.000Z' }));
  await moved.service.checkAll();
  assert.deepEqual(moved.dropped, [['http://s:9800', 5]]);
  assert.equal(moved.queued[0]?.issue, 8, 'read on this PC, so sent to the issue it is now, newest reading winning');
});

test('before a place is sent the server must have said within a minute that the file is that issue; otherwise it is asked', async () => {
  const ctx = setup({ replies: answering(salt()) });
  const place = { server: 'http://s:9800', issue: 5, fingerprint: print(1), page: 2, status: 'reading' as const, updatedAt: '2026-12-01T10:00:00.000Z' };
  await ctx.service.checkAll();
  ctx.asked.length = 0;
  assert.equal(await ctx.service.confirm(place), 'yes');
  assert.equal(ctx.asked.length, 0, 'said a moment ago: no need to ask');
  ctx.state.now += 61_000;
  assert.equal(await ctx.service.confirm(place), 'yes');
  assert.deepEqual(ctx.asked, [[print(1)]]);
});

test('confirming: another issue or no match is "no" and breaks the link; a server that can\'t say, or hasn\'t looked yet, is "unknown"', async () => {
  const place = { server: 'http://s:9800', issue: 5, fingerprint: print(1), page: 2, status: 'reading' as const, updatedAt: '2026-12-01T10:00:00.000Z' };
  const no = setup({ replies: () => ({ files: new Map(), issues: [], complete: true }) });
  no.store.saveMatches(new Map([[print(1), 5]]), [], new Map([[5, JSON.stringify(salt())]]));
  no.store.setMatchServer('http://s:9800');
  assert.equal(await no.service.confirm(place), 'no');
  assert.equal(no.store.matchAnswer(print(1)), null);
  const other = setup({ replies: answering(comic(8)) });
  assert.equal(await other.service.confirm(place), 'no');
  const down = setup({ replies: () => new Error('down') });
  assert.equal(await down.service.confirm(place), 'unknown');
  const old = setup({ replies: () => null });
  assert.equal(await old.service.confirm(place), 'unknown');
  const unlooked = setup({ replies: () => ({ files: new Map(), issues: [], complete: false }) });
  assert.equal(await unlooked.service.confirm(place), 'unknown');
  assert.equal(unlooked.store.matchAnswer(print(1)), undefined, 'and nothing is concluded');
});

test('a link broken by the server saying there is no such issue is asked about afresh', () => {
  const ctx = setup();
  ctx.store.saveMatches(new Map([[print(1), 5]]), [], new Map([[5, JSON.stringify(salt())]]));
  ctx.store.setMatchServer('http://s:9800');
  ctx.service.breakLink({ server: 'http://s:9800', issue: 5, fingerprint: print(1), page: 0, status: 'unread', updatedAt: '2026-12-01T10:00:00.000Z' });
  assert.equal(ctx.store.matchAnswer(print(1)), undefined);
});

// A Reader Launcher download is never listed, but a place read in one still has to reach the server (BUG-087).
const unlisted = (fingerprint: string, lastReadAt: string | null): DeviceComic => ({
  fingerprint, name: 'u.cbz', location: '/cache/u.cbz', pageCount: 26, currentPage: 12, status: 'reading', lastReadAt,
});

test('a place saved for a comic that is not listed is asked about, and sent once the server says it has it', async () => {
  const { store, service, asked, queued } = setup({ listed: [] });
  store.saveComic(unlisted(print(1), '2026-12-13T14:08:01.072Z'));
  await service.checkAll();
  assert.deepEqual(asked, [[print(1)]]);
  assert.deepEqual(queued.map((q) => [q.comic.fingerprint, q.comic.currentPage, q.issue]), [[print(1), 12, 5]]);
});

test('once it has an answer, or with nothing read in it, an unlisted comic is not asked about again', async () => {
  const { store, service, asked } = setup({ listed: [] });
  store.saveComic(unlisted(print(1), '2026-12-13T14:08:01.072Z'));
  store.saveComic(unlisted(print(2), null));
  await service.checkAll();
  await service.checkAll();
  assert.deepEqual(asked, [[print(1)]]);
});

test('a comic both listed and saved is asked about once', async () => {
  const { store, service, asked } = setup({ listed: listed(print(1)) });
  store.saveComic(unlisted(print(1), '2026-12-13T14:08:01.072Z'));
  await service.checkAll();
  assert.deepEqual(asked, [[print(1)]]);
});
