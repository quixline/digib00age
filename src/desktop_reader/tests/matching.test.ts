// Asking the server which of this PC's comics it has, and keeping the answers (v2.12 Item 7, step 1).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import { DeviceStore } from '../src/main/library/device-store.ts';
import { buildCard, matchedTitle } from '../src/main/library/local-files.ts';
import type { Lookups } from '../src/main/library/local-files.ts';
import { MatchService, parseSavedComic } from '../src/main/library/matching.ts';
import { askMatch, MATCH_BATCH, parseMatchReply, parseServerComic } from '../src/main/server/match.ts';
import type { MatchReply } from '../src/main/server/match.ts';
import type { ServerComic } from '../src/shared/types.ts';

const print = (n: number) => n.toString(16).padStart(64, '0');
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

function setup(options: { server?: string | null; listed?: string[]; replies?: (fingerprints: readonly string[]) => MatchReply | null | Error; retryMs?: number } = {}) {
  const store = new DeviceStore(':memory:');
  const state = { server: options.server === undefined ? 'http://s:9800' : options.server, listed: options.listed ?? [print(1), print(2), print(3)] };
  const asked: (readonly string[])[] = [];
  let changes = 0;
  const reply = options.replies ?? ((fps) => ({ files: new Map(fps.filter((f) => f === print(1)).map((f) => [f, 5])), issues: [comic(5)], complete: true }));
  const service = new MatchService({
    store,
    getServer: () => state.server,
    listed: () => state.listed,
    onChanged: () => changes++,
    ask: async (_server, fps) => {
      asked.push(fps);
      const answer = reply(fps);
      if (answer instanceof Error) throw answer;
      return answer;
    },
    retryMs: options.retryMs ?? 0,
  });
  return { store, state, asked, service, changes: () => changes };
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
  state.listed = [print(1), print(2), print(4), print(4)];
  await service.checkNew();
  assert.deepEqual(asked[1], [print(4)], 'a repeated fingerprint is asked once');
  await service.checkAll();
  assert.deepEqual(asked[2], [print(1), print(2), print(4)]);
});

test('a library of thousands is asked about 500 at a time', async () => {
  const many = Array.from({ length: 1201 }, (_, i) => print(i + 100));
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

test('a server that is down, or has no matching, changes nothing and is tried again next time', async () => {
  let mode: 'down' | 'old' | 'ok' = 'down';
  const { store, service } = setup({ replies: (fps) => (mode === 'down' ? new Error('no') : mode === 'old' ? null : { files: new Map(), issues: [], complete: true }) });
  assert.equal(await service.checkAll(), false);
  mode = 'old';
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
  const state = { listed: [print(1)] };
  const service = new MatchService({
    store, getServer: () => 'http://s:9800', listed: () => state.listed, onChanged: () => {}, now: () => now, retryMs: 0,
    ask: async (_s, fps) => (asked.push(fps.length), { files: new Map(), issues: [], complete: true }),
  });
  await service.checkAllIfStale(300_000);
  state.listed = [print(1), print(2)];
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
  comic: () => null, match: () => undefined, issue: () => null, unreadable: () => undefined, missing: () => false, ...over,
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
