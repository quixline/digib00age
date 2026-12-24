// Sending the places read in comics on this PC that the server has (v2.12 Item 7, step 2).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import type { Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { SyncQueue } from '../src/main/progress/sync-queue.ts';
import type { Confirmation, QueuedPlace, ServerPlace } from '../src/main/progress/sync-queue.ts';

interface Post {
  path: string;
  body: { items: { issue_id: number; current_page: number; status: string; updated_at: string }[] };
}

/** A server that records what it is sent and answers each item as [outcome] says (or with [status] for the whole call). */
async function fakeServer() {
  const posts: Post[] = [];
  const control = { status: 200, outcome: (_id: number): Record<string, unknown> => ({ outcome: 'client_applied' }), drop: false };
  const server: Server = createServer((request, response) => {
    let raw = '';
    request.on('data', (chunk) => (raw += chunk));
    request.on('end', () => {
      if (control.drop) return request.socket.destroy();
      const body = JSON.parse(raw);
      posts.push({ path: request.url!, body });
      if (control.status !== 200) return void response.writeHead(control.status).end();
      const results = body.items.map((i: { issue_id: number }) => ({ issue_id: i.issue_id, ...control.outcome(i.issue_id) }));
      response.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify({ results }));
    });
  });
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const origin = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  return { origin, posts, control, close: () => new Promise<void>((resolve) => (server.closeAllConnections(), server.close(() => resolve()))) };
}

async function withQueue(
  run: (ctx: {
    fake: Awaited<ReturnType<typeof fakeServer>>;
    file: string;
    make: (over?: { server?: string | null; confirm?: (p: QueuedPlace) => Promise<Confirmation>; offline?: () => boolean }) => SyncQueue;
    kept: [QueuedPlace, ServerPlace][];
    notFound: QueuedPlace[];
    place: (over?: Partial<QueuedPlace>) => QueuedPlace;
  }) => Promise<void>,
) {
  const dir = await mkdtemp(join(tmpdir(), 'dgb-sync-'));
  const fake = await fakeServer();
  const kept: [QueuedPlace, ServerPlace][] = [];
  const notFound: QueuedPlace[] = [];
  const file = join(dir, 'sync-queue.json');
  const made: SyncQueue[] = [];
  const make: Parameters<typeof run>[0]['make'] = (over = {}) => {
    const queue = new SyncQueue({
      getServer: () => (over.server === undefined ? fake.origin : over.server),
      isOffline: over.offline,
      file,
      confirm: over.confirm ?? (async () => 'yes'),
      onServerKept: (p, k) => kept.push([p, k]),
      onNotFound: (p) => notFound.push(p),
      settleMs: 15,
      retryMs: 60_000,
      timeoutMs: 2000,
    });
    made.push(queue);
    return queue;
  };
  const place = (over: Partial<QueuedPlace> = {}): QueuedPlace => ({
    server: fake.origin, issue: 5, fingerprint: 'f'.repeat(64), page: 3, status: 'reading', updatedAt: '2026-12-12T10:00:00.000Z', ...over,
  });
  try {
    await run({ fake, file, make, kept, notFound, place });
  } finally {
    for (const q of made) await q.stop(100);
    await fake.close();
    await rm(dir, { recursive: true, force: true });
  }
}

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

test('a page turn is sent a moment later with the time it was turned, to /api/sync/progress', async () => {
  await withQueue(async ({ fake, make, place }) => {
    const queue = make();
    queue.start();
    queue.queue(place());
    assert.equal(fake.posts.length, 0, 'waits for the next page turn');
    await sleep(120);
    assert.deepEqual(fake.posts, [{ path: '/api/sync/progress', body: { items: [{ issue_id: 5, current_page: 3, status: 'reading', updated_at: '2026-12-12T10:00:00.000Z' }] } }]);
    assert.equal(queue.waiting.length, 0);
  });
});

test('pages turned quickly send only the latest; the last page and a mark go at once', async () => {
  await withQueue(async ({ fake, make, place }) => {
    const queue = make();
    queue.start();
    for (const page of [1, 2, 3]) queue.queue(place({ page }));
    await sleep(120);
    assert.deepEqual(fake.posts.map((p) => p.body.items.map((i) => i.current_page)), [[3]]);
    queue.queue(place({ page: 23, status: 'read' }), true);
    await sleep(40);
    assert.equal(fake.posts.length, 2);
    assert.equal(fake.posts[1].body.items[0].status, 'read');
  });
});

test('what the server hasn\'t got is kept on disk and sent when the app next starts; a server that is down changes nothing', async () => {
  await withQueue(async ({ fake, make, place, file }) => {
    fake.control.drop = true;
    const first = make();
    first.start();
    first.queue(place({ page: 7 }), true);
    await sleep(80);
    assert.equal(first.waiting.length, 1);
    assert.equal(JSON.parse(await readFile(file, 'utf8')).waiting[0].page, 7);
    await first.stop(100);
    fake.control.drop = false;
    const second = make();
    second.start();
    await sleep(120);
    assert.equal(second.waiting.length, 0);
    assert.equal(fake.posts.at(-1)?.body.items[0].current_page, 7);
  });
});

test('the server keeping its own newer place hands it back; an issue it doesn\'t have is reported', async () => {
  await withQueue(async ({ fake, make, place, kept, notFound }) => {
    fake.control.outcome = (id) => (id === 5 ? { outcome: 'server_kept', status: 'read', current_page: 23, last_read_at: '2026-12-13T00:00:00+00:00' } : { outcome: 'not_found' });
    const queue = make();
    queue.start();
    queue.queue(place(), true);
    queue.queue(place({ issue: 6, fingerprint: 'e'.repeat(64) }), true);
    await sleep(120);
    assert.deepEqual(kept.map(([p, k]) => [p.issue, k]), [[5, { status: 'read', page: 23, lastReadAt: '2026-12-13T00:00:00+00:00' }]]);
    assert.deepEqual(notFound.map((p) => p.issue), [6]);
    assert.equal(queue.waiting.length, 0, 'both are done with');
  });
});

test('nothing is sent for a file the server can no longer vouch for: "no" drops it, "unknown" holds it', async () => {
  await withQueue(async ({ fake, make, place }) => {
    const verdicts = new Map<number, Confirmation>([[5, 'no'], [6, 'unknown'], [7, 'yes']]);
    const queue = make({ confirm: async (p) => verdicts.get(p.issue)! });
    queue.start();
    for (const issue of [5, 6, 7]) queue.queue(place({ issue, fingerprint: String(issue).repeat(64) }), true);
    await sleep(120);
    assert.deepEqual(fake.posts.flatMap((p) => p.body.items.map((i) => i.issue_id)), [7]);
    assert.deepEqual(queue.waiting.map((p) => p.issue), [6]);
    assert.equal(queue.hasWaiting('6'.repeat(64)), true);
    assert.equal(queue.hasWaiting('5'.repeat(64)), false);
  });
});

test('a place for a server that is no longer the saved one is dropped, unsent; so is one whose link was broken', async () => {
  await withQueue(async ({ fake, make, place }) => {
    const queue = make({ server: 'http://other:9800' });
    queue.start();
    queue.queue(place(), true);
    await sleep(60);
    assert.equal(fake.posts.length, 0);
    assert.equal(queue.waiting.length, 0);
    const again = make();
    again.queue(place({ page: 5 }));
    again.drop(fake.origin, 5);
    await sleep(80);
    assert.equal(fake.posts.length, 0);
  });
});

test('a refusal is not sent again; a server without the route or with an error keeps the places for later', async () => {
  await withQueue(async ({ fake, make, place }) => {
    const queue = make();
    queue.start();
    fake.control.status = 422;
    queue.queue(place(), true);
    await sleep(80);
    assert.equal(queue.waiting.length, 0);
    for (const status of [404, 500]) {
      fake.control.status = status;
      queue.queue(place({ page: status }), true);
      await sleep(80);
      assert.equal(queue.waiting.length, 1, `${status} keeps it`);
    }
    fake.control.status = 200;
    await queue.flush(500);
    assert.equal(queue.waiting.length, 0);
  });
});

test('more than a hundred places go in batches', async () => {
  await withQueue(async ({ fake, make, place }) => {
    const queue = make();
    queue.start();
    for (let issue = 1; issue <= 230; issue++) queue.queue(place({ issue, fingerprint: String(issue).padStart(64, '0') }), true);
    await queue.flush(2000);
    assert.deepEqual(fake.posts.map((p) => p.body.items.length).reduce((a, b) => a + b, 0), 230);
    assert.ok(fake.posts.every((p) => p.body.items.length <= 100));
  });
});

test('a damaged or odd queue file is read as far as it makes sense', async () => {
  await withQueue(async ({ make, file }) => {
    const { writeFile } = await import('node:fs/promises');
    await writeFile(file, JSON.stringify({ waiting: [{ server: 'http://x', issue: 1, fingerprint: 'a', page: 1, status: 'reading', updatedAt: '2026-12-01T00:00:00Z' }, { issue: 'no' }, { server: 'http://x', issue: 2, fingerprint: 'b', page: -1, status: 'reading', updatedAt: 'x' }] }));
    const queue = make({ server: null });
    queue.start();
    await sleep(40);
    assert.equal(queue.waiting.length, 0, 'the one good place was for another server, so it went');
  });
});

test('gone offline (v2.18 Item 5), places wait unasked and unsent, kept on disk, and go once back online', async () => {
  await withQueue(async ({ fake, make, place, file }) => {
    let offline = true;
    let confirms = 0;
    const queue = make({ offline: () => offline, confirm: async () => (confirms++, 'yes') });
    queue.start();
    queue.queue(place({ page: 9 }), true);
    await sleep(80);
    await queue.flush(100);
    assert.equal(fake.posts.length, 0);
    assert.equal(confirms, 0, 'the server is not asked whether the file is still the issue');
    assert.equal(queue.waiting.length, 1);
    assert.equal(JSON.parse(await readFile(file, 'utf8')).waiting[0].page, 9);

    offline = false;
    await queue.flush(1000);
    assert.equal(fake.posts.at(-1)?.body.items[0].current_page, 9);
    assert.equal(queue.waiting.length, 0);
  });
});
