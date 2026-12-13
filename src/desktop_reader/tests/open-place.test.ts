// Opening a comic on this PC that the server has (BUG-084): the place to open at is the server's, asked for before the first
// page is shown, with this PC's place if the server doesn't answer in time. The real store, matching and sync queue, against
// a stand-in server.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DeviceStore } from '../src/main/library/device-store.ts';
import { MatchService } from '../src/main/library/matching.ts';
import { openPlaceFromServer, savePage } from '../src/main/library/places.ts';
import type { ComicIdentity } from '../src/main/library/places.ts';
import { SyncQueue } from '../src/main/progress/sync-queue.ts';

const PRINT = 'a'.repeat(64);
const comic: ComicIdentity = { fingerprint: PRINT, name: 'a.cbz', location: '/comics/a.cbz', pageCount: 150 };
const earlier = '2026-12-01T10:00:00.000Z';
const later = '2026-12-13T01:38:03.000Z';

/** What the stand-in server has for issue 20, and what it was sent. */
interface Stand {
  page: number;
  status: string;
  lastReadAt: string | null;
  hasIt: boolean;
  answers: boolean;
  sent: { current_page: number }[];
}

async function setUp(t: { after(fn: () => void): void }) {
  const stand: Stand = { page: 72, status: 'reading', lastReadAt: later, hasIt: true, answers: true, sent: [] };
  const http = createServer((request, response) => {
    let raw = '';
    request.on('data', (chunk) => (raw += chunk));
    request.on('end', () => {
      if (!stand.answers) return; // never answers
      const json = (body: unknown) => response.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));
      if (request.url === '/api/match') {
        return void json({
          files: stand.hasIt ? { [PRINT]: 20 } : {},
          issues: stand.hasIt ? [{ issue_id: 20, series: 'S', read_status: stand.status, current_page: stand.page, last_read_at: stand.lastReadAt }] : [],
          complete: true,
        });
      }
      const [item] = (JSON.parse(raw) as { items: { current_page: number; status: string; updated_at: string }[] }).items;
      stand.sent.push(item);
      // Last write wins, as the server decides.
      if (stand.lastReadAt && Date.parse(stand.lastReadAt) > Date.parse(item.updated_at)) {
        return void json({ results: [{ issue_id: 20, outcome: 'server_kept', status: stand.status, current_page: stand.page, last_read_at: stand.lastReadAt }] });
      }
      Object.assign(stand, { page: item.current_page, status: item.status, lastReadAt: item.updated_at });
      json({ results: [{ issue_id: 20, outcome: 'client_applied' }] });
    });
  });
  await new Promise<void>((resolve) => http.listen(0, '127.0.0.1', resolve));
  const origin = `http://127.0.0.1:${(http.address() as AddressInfo).port}`;
  const folder = mkdtempSync(join(tmpdir(), 'd00-open-'));
  const store = new DeviceStore(':memory:');
  let matching: MatchService;
  const queue = new SyncQueue({
    getServer: () => origin,
    file: join(folder, 'queue.json'),
    confirm: (place) => matching.confirm(place),
    onServerKept: (place, kept) => matching.adoptServerPlace(place, kept),
  });
  matching = new MatchService({
    store,
    getServer: () => origin,
    listed: () => [],
    hasWaiting: (fingerprint) => queue.hasWaiting(fingerprint),
    queuePlace: (held, issue) =>
      queue.queue({ server: origin, issue, fingerprint: held.fingerprint, page: held.currentPage, status: held.status, updatedAt: held.lastReadAt! }, true),
    dropWaiting: (server, issue) => queue.drop(server, issue),
    onChanged: () => {},
    retryMs: 0,
  });
  t.after(() => {
    http.closeAllConnections();
    http.close();
    rmSync(folder, { recursive: true, force: true });
  });
  const side = { send: (ms: number) => queue.flush(ms), ask: (which: ComicIdentity) => matching.refresh(which) };
  const open = (limitMs = 2000) => openPlaceFromServer(store, comic, new Date(), side, limitMs);
  const readHere = (page: number, at: string) =>
    store.saveComic({ ...comic, currentPage: page, status: 'reading', lastReadAt: at });
  return { stand, store, queue, matching, origin, open, readHere };
}

test('a comic new to this PC opens where the server has it', async (t) => {
  const { open, stand } = await setUp(t);
  const opened = await open();
  assert.equal(opened.startPage, 72);
  assert.deepEqual(stand.sent, [], 'opening is not reading: nothing is sent');
});

test('a page turned after opening is sent from the server place, not from page 1', async (t) => {
  const { open, store, queue, origin, stand } = await setUp(t);
  const opened = await open();
  const turned = savePage(store, opened.comic, opened.startPage + 1, new Date());
  queue.queue({ server: origin, issue: 20, fingerprint: PRINT, page: turned.currentPage, status: turned.status, updatedAt: turned.lastReadAt! }, true);
  await queue.flush();
  assert.deepEqual(stand.sent.map((s) => s.current_page), [73]);
});

test('a comic already linked, then read further elsewhere, opens at the newer place', async (t) => {
  const { open, stand } = await setUp(t);
  await open();
  stand.page = 90;
  assert.equal((await open()).startPage, 90);
});

test('read further on this PC before the server was ever asked: this PC\'s newer place wins and is sent', async (t) => {
  const { open, readHere, stand } = await setUp(t);
  stand.lastReadAt = earlier;
  readHere(100, later);
  assert.equal((await open()).startPage, 100);
  assert.deepEqual(stand.sent.map((s) => s.current_page), [100]);
});

test('read further on the server since, before this PC was ever linked: the server\'s newer place wins', async (t) => {
  const { open, readHere } = await setUp(t);
  readHere(5, earlier);
  assert.equal((await open()).startPage, 72);
});

test('a comic the server doesn\'t have opens at this PC\'s place', async (t) => {
  const { open, readHere, stand } = await setUp(t);
  stand.hasIt = false;
  readHere(5, earlier);
  assert.equal((await open()).startPage, 5);
});

test('a server that doesn\'t answer in time: this PC\'s place, without waiting longer than the limit', async (t) => {
  const { open, readHere, stand } = await setUp(t);
  stand.answers = false;
  readHere(5, earlier);
  const started = Date.now();
  assert.equal((await open(200)).startPage, 5);
  assert.ok(Date.now() - started < 1500, 'gave up at the limit');
});

test('with no server there is nothing to ask', async () => {
  const store = new DeviceStore(':memory:');
  assert.equal((await openPlaceFromServer(store, comic, new Date(), null)).startPage, 0);
});
