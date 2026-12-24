// Keeping the server's place in a streamed comic (v2.12 Item 3, step 4).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import type { Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { ProgressReporter } from '../src/main/progress/progress-reporter.ts';
import { fetchIssue, issueLabel } from '../src/main/server/issues.ts';

interface Post {
  path: string;
  body: Record<string, unknown>;
}

/** A server that records the progress posts it is sent and answers with [status] (or drops the connection if 0). */
async function fakeServer(answer: { status: number } = { status: 200 }, issue: object | null = {}) {
  const posts: Post[] = [];
  const server: Server = createServer((request, response) => {
    let raw = '';
    request.on('data', (chunk) => (raw += chunk));
    request.on('end', () => {
      if (request.method === 'POST') {
        if (answer.status === 0) return request.socket.destroy();
        posts.push({ path: request.url!, body: JSON.parse(raw) });
        response.writeHead(answer.status, { 'Content-Type': 'application/json' }).end('{}');
      } else if (issue && request.url?.startsWith('/api/issue/')) {
        response.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(issue));
      } else response.writeHead(404).end();
    });
  });
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const origin = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  return { origin, posts, answer, close: () => new Promise<void>((resolve) => (server.closeAllConnections(), server.close(() => resolve()))) };
}

async function withReporter(
  run: (ctx: { fake: Awaited<ReturnType<typeof fakeServer>>; file: string; make: (server?: string | null, offline?: () => boolean) => ProgressReporter }) => Promise<void>,
  answer?: { status: number },
) {
  const dir = await mkdtemp(join(tmpdir(), 'dgb-progress-'));
  const fake = await fakeServer(answer);
  const file = join(dir, 'queue.json');
  const reporters: ProgressReporter[] = [];
  const make = (server: string | null = fake.origin, offline?: () => boolean) => {
    const reporter = new ProgressReporter({ getServer: () => server, isOffline: offline, file, settleMs: 40, retryMs: 60, timeoutMs: 1000 });
    reporters.push(reporter);
    return reporter;
  };
  try {
    await run({ fake, file, make });
  } finally {
    for (const reporter of reporters) await reporter.stop(200);
    await fake.close();
    await rm(dir, { recursive: true, force: true });
  }
}

const wait = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));
async function until(check: () => boolean, what: string): Promise<void> {
  for (let i = 0; i < 100; i++) {
    if (check()) return;
    await wait(20);
  }
  assert.fail(`never happened: ${what}`);
}

test('a page turn is posted as the page reached, once the turns have settled', async () => {
  await withReporter(async ({ fake, make }) => {
    const reporter = make();
    reporter.start();
    reporter.report(7, 1, 10);
    reporter.report(7, 2, 10);
    reporter.report(7, 3, 10);
    assert.equal(fake.posts.length, 0); // not yet: a page a turn would be a post a turn
    await until(() => fake.posts.length > 0, 'the post');
    await wait(100);
    assert.deepEqual(fake.posts, [{ path: '/api/progress/7', body: { current_page: 3 } }]);
  });
});

test('the last page is posted at once and marks the issue read', async () => {
  await withReporter(async ({ fake, make }) => {
    const reporter = make();
    reporter.start();
    reporter.report(7, 9, 10);
    await until(() => fake.posts.length === 1, 'the post');
    assert.deepEqual(fake.posts[0], { path: '/api/progress/7', body: { current_page: 9, status: 'read' } });
  });
});

test('a one-page comic is read on opening', async () => {
  await withReporter(async ({ fake, make }) => {
    const reporter = make();
    reporter.start();
    reporter.report(3, 0, 1);
    await until(() => fake.posts.length === 1, 'the post');
    assert.deepEqual(fake.posts[0]?.body, { current_page: 0, status: 'read' });
  });
});

test('what the server did not take is kept on disk, one place per issue, and sent when it is back', async () => {
  await withReporter(async ({ fake, file, make }) => {
    fake.answer.status = 0; // the server is down
    const reporter = make();
    reporter.start();
    reporter.report(7, 2, 10);
    reporter.report(8, 4, 10);
    await wait(120);
    reporter.report(7, 5, 10); // a later place for 7 replaces the earlier one
    await wait(120);
    await reporter.flush(300);
    assert.deepEqual(reporter.waiting.map((w) => [w.issue, w.page]).sort(), [[7, 5], [8, 4]]);
    const saved = JSON.parse(await readFile(file, 'utf8'));
    assert.equal(saved.waiting.length, 2);

    fake.answer.status = 200; // back again: the minute timer sends them
    await until(() => fake.posts.length === 2, 'the retry');
    assert.deepEqual(fake.posts.map((p) => [p.path, p.body.current_page]).sort(), [['/api/progress/7', 5], ['/api/progress/8', 4]]);
    await until(() => reporter.waiting.length === 0, 'the queue to empty');
    await wait(50);
    assert.deepEqual(JSON.parse(await readFile(file, 'utf8')).waiting, []);
  });
});

test('a place left on disk by an earlier run is sent when the app starts', async () => {
  await withReporter(async ({ fake, file, make }) => {
    await writeFile(file, JSON.stringify({ waiting: [{ server: fake.origin, issue: 12, page: 6, read: false }] }));
    make().start();
    await until(() => fake.posts.length === 1, 'the post');
    assert.deepEqual(fake.posts[0], { path: '/api/progress/12', body: { current_page: 6 } });
  });
});

test('a place the server refuses outright is dropped, not tried for ever', async () => {
  await withReporter(
    async ({ fake, make }) => {
      const reporter = make();
      reporter.start();
      reporter.report(7, 9, 10); // the last page: sent at once
      await until(() => fake.posts.length === 1, 'the post');
      await wait(50);
      assert.equal(reporter.waiting.length, 0);
      await wait(200);
      assert.equal(fake.posts.length, 1);
    },
    { status: 404 },
  );
});

test('a server error is kept for another try', async () => {
  await withReporter(
    async ({ fake, make }) => {
      const reporter = make();
      reporter.start();
      reporter.report(7, 9, 10);
      await until(() => fake.posts.length >= 2, 'a second try');
      assert.equal(reporter.waiting.length, 1);
      fake.answer.status = 200;
      await until(() => reporter.waiting.length === 0, 'the queue to empty');
    },
    { status: 503 },
  );
});

test('a place for a server that is no longer the saved one is dropped', async () => {
  await withReporter(async ({ fake, file, make }) => {
    await writeFile(file, JSON.stringify({ waiting: [{ server: 'http://127.0.0.1:1', issue: 5, page: 2, read: false }] }));
    const reporter = make();
    reporter.start();
    await wait(100);
    assert.equal(fake.posts.length, 0);
    assert.equal(reporter.waiting.length, 0);
  });
});

test('nothing is posted when no server is saved', async () => {
  await withReporter(async ({ fake, make }) => {
    const reporter = make(null);
    reporter.start();
    reporter.report(7, 9, 10);
    await wait(100);
    assert.equal(fake.posts.length, 0);
    assert.equal(reporter.waiting.length, 0);
  });
});

test('a damaged or oddly shaped queue file is ignored, not trusted', async () => {
  await withReporter(async ({ fake, file, make }) => {
    await writeFile(file, '{ not json');
    make().start();
    await wait(80);
    assert.equal(fake.posts.length, 0);
    await writeFile(file, JSON.stringify({ waiting: [{ server: fake.origin, issue: 'x', page: -1, read: 'yes' }, 5, null] }));
    const reporter = make();
    reporter.start();
    await wait(80);
    assert.equal(fake.posts.length, 0);
    assert.equal(reporter.waiting.length, 0);
  });
});

test('closing sends what is waiting, and gives up on a server that is down', async () => {
  await withReporter(async ({ fake, file, make }) => {
    const reporter = make();
    reporter.start();
    reporter.report(7, 3, 10);
    await reporter.stop(1000); // no wait for the settle: closing sends it now
    assert.deepEqual(fake.posts, [{ path: '/api/progress/7', body: { current_page: 3 } }]);

    fake.answer.status = 0;
    const second = make();
    second.start();
    second.report(8, 2, 10);
    const began = Date.now();
    await second.stop(1000);
    assert.ok(Date.now() - began < 900);
    assert.equal(JSON.parse(await readFile(file, 'utf8')).waiting[0].issue, 8);
  });
});

// --- the issue the reader is about to open ---

test('an issue is named like the mobile app names it', () => {
  assert.equal(issueLabel('Neon Harbour', '3', null, 9), 'Neon Harbour #3');
  assert.equal(issueLabel('Neon Harbour', 3, null, 9), 'Neon Harbour #3');
  assert.equal(issueLabel('Neon Harbour', null, null, 9), 'Neon Harbour');
  assert.equal(issueLabel(null, '2', 'The Heist', 9), 'The Heist #2');
  assert.equal(issueLabel(null, null, null, 9), 'Issue 9');
});

test('the server\'s answer for an issue gives its name, resume page and next issue', async () => {
  const fake = await fakeServer({ status: 200 }, { series: 'Neon Harbour', number: '3', current_page: 12, next_issue_id: 44 });
  try {
    assert.deepEqual(await fetchIssue(fake.origin, 9), { id: 9, label: 'Neon Harbour #3', currentPage: 12, nextIssueId: 44 });
  } finally {
    await fake.close();
  }
});

test('an issue the server has not read yet starts at the first page with nothing after it', async () => {
  const fake = await fakeServer({ status: 200 }, { series: 'S', number: '1', current_page: null, next_issue_id: null });
  try {
    const info = await fetchIssue(fake.origin, 9);
    assert.equal(info.currentPage, 0);
    assert.equal(info.nextIssueId, null);
  } finally {
    await fake.close();
  }
});

test('an issue the server does not have is said so plainly', async () => {
  const fake = await fakeServer({ status: 200 }, null);
  try {
    await assert.rejects(() => fetchIssue(fake.origin, 9), { message: "The server couldn't find that comic." });
  } finally {
    await fake.close();
  }
});

test('gone offline (v2.18 Item 5), a place waits on disk and is sent once back online', async () => {
  await withReporter(async ({ fake, file, make }) => {
    let offline = true;
    const reporter = make(undefined, () => offline);
    reporter.start();
    reporter.report(7, 9, 10);
    await wait(150);
    await reporter.flush(200);
    assert.equal(fake.posts.length, 0);
    assert.deepEqual(reporter.waiting.map((w) => [w.issue, w.page]), [[7, 9]]);
    assert.equal(JSON.parse(await readFile(file, 'utf8')).waiting.length, 1);

    offline = false;
    await reporter.flush(1000);
    assert.deepEqual(fake.posts.map((p) => [p.path, p.body.current_page]), [['/api/progress/7', 9]]);
  });
});
