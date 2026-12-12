// The page sources and the two protocols the window reads pages through (v2.12 Item 3, step 1).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import type { IncomingMessage, Server, ServerResponse } from 'node:http';
import type { AddressInfo } from 'node:net';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { LocalComics } from '../src/main/pages/local-pages.ts';
import { PageCache, PageError } from '../src/main/pages/page-cache.ts';
import type { PageData } from '../src/main/pages/page-cache.ts';
import {
  handlePageSchemes,
  localPageResponse,
  parseLocalUrl,
  parseServerUrl,
  registerPageSchemes,
  serverPageResponse,
} from '../src/main/pages/protocols.ts';
import { MAX_PAGE_BYTES, ServerPages } from '../src/main/pages/server-pages.ts';
import { buildZip } from './support/zip-builder.ts';

const page = (text: string, type = 'image/jpeg'): PageData => ({ bytes: new TextEncoder().encode(text), type });
const text = (data: PageData) => new TextDecoder().decode(data.bytes);
const settle = () => new Promise((resolve) => setTimeout(resolve, 50));

async function until(check: () => boolean, what: string): Promise<void> {
  for (let i = 0; i < 100; i++) {
    if (check()) return;
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
  assert.fail(`never happened: ${what}`);
}

// --- the memory of pages ---

test('a page asked for twice is read once, even when both ask at the same time', async () => {
  const cache = new PageCache();
  let reads = 0;
  const load = async () => (reads++, page('a'));
  const [first, second] = await Promise.all([cache.get('k', load), cache.get('k', load)]);
  await cache.get('k', load);
  assert.equal(reads, 1);
  assert.equal(first, second);
});

test('a failed read is not remembered, so the next ask tries again', async () => {
  const cache = new PageCache();
  let reads = 0;
  const load = async () => {
    if (++reads === 1) throw new Error('no');
    return page('ok');
  };
  await assert.rejects(cache.get('k', load), /no/);
  assert.equal(text(await cache.get('k', load)), 'ok');
});

test('when the memory is full the page not looked at for longest goes first', async () => {
  const cache = new PageCache(10);
  const keep = (key: string) => cache.get(key, async () => page('1234'));
  await keep('a');
  await keep('b');
  await keep('a'); // a is now newer than b
  await keep('c'); // 12 bytes: one has to go
  assert.equal(cache.size, 8);
  let reads = 0;
  const again = (key: string) => cache.get(key, async () => (reads++, page('1234')));
  await again('a');
  await again('c');
  assert.equal(reads, 0, 'a and c were kept');
  await again('b');
  assert.equal(reads, 1, 'b was dropped');
});

test('a page bigger than the whole memory is given but not kept', async () => {
  const cache = new PageCache(3);
  assert.equal(text(await cache.get('k', async () => page('abcdef'))), 'abcdef');
  assert.equal(cache.size, 0);
});

test('forgetting a comic drops its pages, including one still being read', async () => {
  const cache = new PageCache();
  await cache.get('x/1', async () => page('1'));
  await cache.get('y/1', async () => page('2'));
  let release!: () => void;
  const slow = cache.get('x/2', () => new Promise((resolve) => (release = () => resolve(page('3')))));
  cache.forget('x/');
  release();
  await slow; // the one that asked still gets it
  assert.equal(cache.size, 1, 'only y/1 is kept');
});

test('a read-ahead that fails says nothing', async () => {
  const cache = new PageCache();
  cache.prefetch('k', async () => {
    throw new Error('no');
  });
  await settle(); // an unhandled rejection would fail the run
});

// --- pages from the server ---

interface Fake {
  server: Server;
  origin: string;
  asked: string[];
}

async function fakeServer(handler: (url: string, res: ServerResponse, req: IncomingMessage) => void): Promise<Fake> {
  const asked: string[] = [];
  const server = createServer((req, res) => {
    asked.push(req.url ?? '');
    handler(req.url ?? '', res, req);
  });
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const origin = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  return { server, origin, asked };
}

const stop = (fake: Fake) => new Promise<void>((resolve) => fake.server.close(() => resolve()));

/** A server with issue 7 of [count] pages, each page's bytes being "page-<n>". */
function comicServer(count: number) {
  return fakeServer((url, res) => {
    const match = /^\/api\/page\/7\/(\d+)$/.exec(url);
    if (url === '/api/issue/7/pages') {
      res.setHeader('Content-Type', 'application/json').end(JSON.stringify({ issue_id: 7, page_count: count }));
    } else if (match && Number(match[1]) < count) {
      res.setHeader('Content-Type', 'image/png').end(`page-${match[1]}`);
    } else {
      res.statusCode = 404;
      res.end('{}');
    }
  });
}

test('a server page comes back with its picture type, from the saved server only', async (t) => {
  const fake = await comicServer(5);
  t.after(() => stop(fake));
  const pages = new ServerPages({ getServer: () => fake.origin });
  const got = await pages.page(7, 3);
  assert.equal(text(got), 'page-3');
  assert.equal(got.type, 'image/png');
  assert.ok(fake.asked.includes('/api/page/7/3'));
});

test('a page seen is kept, and the next two are fetched ahead', async (t) => {
  const fake = await comicServer(10);
  t.after(() => stop(fake));
  const pages = new ServerPages({ getServer: () => fake.origin });
  await pages.page(7, 0);
  await until(() => fake.asked.includes('/api/page/7/2'), 'page 2 fetched ahead');
  assert.deepEqual([...new Set(fake.asked)].sort(), ['/api/page/7/0', '/api/page/7/1', '/api/page/7/2']);
  const before = fake.asked.length;
  assert.equal(text(await pages.page(7, 1)), 'page-1');
  assert.equal(text(await pages.page(7, 0)), 'page-0');
  await until(() => fake.asked.includes('/api/page/7/3'), 'page 3 fetched ahead');
  assert.equal(fake.asked.filter((u) => u === '/api/page/7/1').length, 1, 'page 1 came from memory');
  assert.ok(fake.asked.length > before);
});

test('once the page count is known, nothing is fetched past the last page', async (t) => {
  const fake = await comicServer(3);
  t.after(() => stop(fake));
  const pages = new ServerPages({ getServer: () => fake.origin });
  assert.equal(await pages.pageCount(7), 3);
  await pages.page(7, 2);
  await settle();
  assert.ok(!fake.asked.some((u) => u === '/api/page/7/3'));
});

test('the server is read from the settings at each request, and pages of another one are not reused', async (t) => {
  const a = await comicServer(3);
  const b = await fakeServer((url, res) => {
    res.setHeader('Content-Type', 'image/jpeg').end(`other-${url}`);
  });
  t.after(() => Promise.all([stop(a), stop(b)]));
  let current: string | null = a.origin;
  const pages = new ServerPages({ getServer: () => current });
  assert.equal(text(await pages.page(7, 0)), 'page-0');
  current = b.origin;
  assert.equal(text(await pages.page(7, 0)), 'other-/api/page/7/0');
  current = null;
  await assert.rejects(pages.page(7, 0), (e) => e instanceof PageError && e.status === 404 && /No server/.test(e.message));
});

test('a page the server has not got is a 404; any other trouble is a 502', async (t) => {
  const fake = await comicServer(2);
  t.after(() => stop(fake));
  const pages = new ServerPages({ getServer: () => fake.origin });
  await assert.rejects(pages.page(7, 9), (e) => e instanceof PageError && e.status === 404);
  await assert.rejects(pages.page(8, 0), (e) => e instanceof PageError && e.status === 404);

  const broken = await fakeServer((_url, res) => {
    res.statusCode = 500;
    res.end('boom');
  });
  t.after(() => stop(broken));
  await assert.rejects(
    new ServerPages({ getServer: () => broken.origin }).page(7, 0),
    (e) => e instanceof PageError && e.status === 502 && /error \(500\)/.test(e.message),
  );
});

test('a server that is not there is a 502 naming it', async () => {
  const pages = new ServerPages({ getServer: () => 'http://127.0.0.1:1' });
  await assert.rejects(
    pages.page(7, 0),
    (e) => e instanceof PageError && e.status === 502 && e.message === "The server at http://127.0.0.1:1 didn't answer.",
  );
});

test('an answer that is not a picture is refused', async (t) => {
  const fake = await fakeServer((_url, res) => {
    res.setHeader('Content-Type', 'text/html').end('<script>alert(1)</script>');
  });
  t.after(() => stop(fake));
  await assert.rejects(
    new ServerPages({ getServer: () => fake.origin }).page(7, 0),
    (e) => e instanceof PageError && e.status === 502 && /not a picture/.test(e.message),
  );
});

test('a redirect is not followed', async (t) => {
  const fake = await fakeServer((_url, res) => {
    res.statusCode = 302;
    res.setHeader('Location', 'http://127.0.0.1:1/elsewhere').end();
  });
  t.after(() => stop(fake));
  await assert.rejects(
    new ServerPages({ getServer: () => fake.origin }).page(7, 0),
    (e) => e instanceof PageError && e.status === 502 && /redirect/.test(e.message),
  );
});

test('a page that says it is enormous is refused before it is read', async (t) => {
  const fake = await fakeServer((_url, res) => {
    res.setHeader('Content-Type', 'image/png').setHeader('Content-Length', String(MAX_PAGE_BYTES + 1));
    res.flushHeaders();
    res.destroy();
  });
  t.after(() => stop(fake));
  await assert.rejects(new ServerPages({ getServer: () => fake.origin }).page(7, 0), (e) => e instanceof PageError);
});

test('a comic that is not there says so, and a nonsense answer is not trusted', async (t) => {
  const fake = await fakeServer((_url, res) => {
    res.setHeader('Content-Type', 'application/json').end('{"page_count":"many"}');
  });
  t.after(() => stop(fake));
  await assert.rejects(new ServerPages({ getServer: () => fake.origin }).pageCount(7), /answer this app can't read/);
  const gone = await comicServer(1);
  t.after(() => stop(gone));
  await assert.rejects(new ServerPages({ getServer: () => gone.origin }).pageCount(9), /couldn't find that comic/);
});

test('an issue or page number that is not one is refused without asking the server', async (t) => {
  const fake = await comicServer(2);
  t.after(() => stop(fake));
  const pages = new ServerPages({ getServer: () => fake.origin });
  for (const [issue, number] of [[0, 0], [-1, 0], [7, -1], [7, 1.5], [Number.NaN, 0]]) {
    await assert.rejects(pages.page(issue, number), (e) => e instanceof PageError && e.status === 404);
  }
  assert.deepEqual(fake.asked, []);
});

// --- pages from a file ---

async function withFolder(body: (folder: string) => Promise<void>): Promise<void> {
  const folder = await mkdtemp(join(tmpdir(), 'dgb-pages-'));
  try {
    await body(folder);
  } finally {
    await rm(folder, { recursive: true, force: true });
  }
}

const comicFile = (entries: Parameters<typeof buildZip>[0]) => buildZip(entries);

test('a comic opens by path and its pages come back in name order, by token', async () => {
  await withFolder(async (folder) => {
    const path = join(folder, 'Issue 1.cbz');
    await writeFile(
      path,
      comicFile([
        { name: '2.png', data: 'two' },
        { name: '10.jpg', data: 'ten' }, // "10" sorts before "2" by code unit
        { name: 'notes.txt', data: 'not a page' },
        { name: '.hidden.jpg', data: 'junk' },
        { name: '3.webp', data: 'three', method: 8 },
      ]),
    );
    const comics = new LocalComics();
    const opened = await comics.open(path);
    assert.equal(opened.pageCount, 3);
    assert.equal(opened.fileName, 'Issue 1.cbz');
    assert.match(opened.token, /^c[0-9a-f]{32}$/);
    assert.ok(!opened.token.includes('Issue'), 'the token does not carry the path');
    const first = await comics.page(opened.token, 0);
    assert.equal(text(first), 'ten');
    assert.equal(first.type, 'image/jpeg');
    assert.equal(text(await comics.page(opened.token, 1)), 'two');
    assert.equal((await comics.page(opened.token, 1)).type, 'image/png');
    const third = await comics.page(opened.token, 2);
    assert.equal(text(third), 'three');
    assert.equal(third.type, 'image/webp');
  });
});

test('two comics get different tokens and each reads only its own pages', async () => {
  await withFolder(async (folder) => {
    await writeFile(join(folder, 'a.cbz'), comicFile([{ name: '1.jpg', data: 'from-a' }]));
    await writeFile(join(folder, 'b.cbz'), comicFile([{ name: '1.jpg', data: 'from-b' }]));
    const comics = new LocalComics();
    const a = await comics.open(join(folder, 'a.cbz'));
    const b = await comics.open(join(folder, 'b.cbz'));
    assert.notEqual(a.token, b.token);
    assert.equal(text(await comics.page(a.token, 0)), 'from-a');
    assert.equal(text(await comics.page(b.token, 0)), 'from-b');
  });
});

test('an unknown token, a closed comic and a page out of range are 404s', async () => {
  await withFolder(async (folder) => {
    await writeFile(join(folder, 'a.cbz'), comicFile([{ name: '1.jpg', data: 'x' }, { name: '2.jpg', data: 'y' }]));
    const comics = new LocalComics();
    const { token } = await comics.open(join(folder, 'a.cbz'));
    const refused = (e: unknown) => e instanceof PageError && e.status === 404;
    await assert.rejects(comics.page(`c${'0'.repeat(32)}`, 0), refused);
    await assert.rejects(comics.page(token, 2), refused);
    await assert.rejects(comics.page(token, -1), refused);
    await assert.rejects(comics.page(token, 0.5), refused);
    comics.close(token);
    await assert.rejects(comics.page(token, 0), refused);
  });
});

test('the next pages are unpacked ahead, so they are there even if the file goes', async () => {
  await withFolder(async (folder) => {
    const path = join(folder, 'a.cbz');
    await writeFile(path, comicFile([1, 2, 3, 4].map((n) => ({ name: `${n}.jpg`, data: `page ${n}` }))));
    const cache = new PageCache();
    const comics = new LocalComics({ cache });
    const { token } = await comics.open(path);
    await comics.page(token, 0);
    await until(() => cache.size === 'page 1page 2page 3'.length, 'pages 1 and 2 read ahead');
    await rm(path);
    assert.equal(text(await comics.page(token, 2)), 'page 3');
  });
});

test('a file that is not a readable comic says why, in words fit to show', async () => {
  await withFolder(async (folder) => {
    const comics = new LocalComics();
    const open = (name: string, data: Uint8Array | string) => writeFile(join(folder, name), data).then(() => comics.open(join(folder, name)));
    await assert.rejects(open('text.cbz', 'just words'), { message: "This file isn't a kind of comic archive the app can read." });
    await assert.rejects(open('cut.cbz', comicFile([{ name: '1.jpg', data: 'x' }]).subarray(0, 40)), { message: "This file looks damaged or cut short, so the app can't read it." });
    await assert.rejects(open('rar.cbr', Uint8Array.from([0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x00, 1, 2, 3])), {
      message: "This file looks damaged or cut short, so the app can't read it.",
    });
    await assert.rejects(open('empty.cbz', comicFile([{ name: 'readme.txt', data: 'no pictures' }])), { message: 'This comic has no pages.' });
    await assert.rejects(comics.open(join(folder, 'missing.cbz')), { message: "That file couldn't be found." });
  });
});

test('a page whose list says it is enormous is refused before it is unpacked', async () => {
  await withFolder(async (folder) => {
    // The list in the zip says 128 MiB + 1; the stored bytes are tiny, so unpacking it would fail anyway.
    const bytes = comicFile([{ name: '1.jpg', data: 'x' }]);
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const central = [...Array(bytes.length - 4).keys()].find((i) => view.getUint32(i, true) === 0x02014b50)!;
    view.setUint32(central + 24, MAX_PAGE_BYTES + 1, true);
    await writeFile(join(folder, 'big.cbz'), bytes);
    const comics = new LocalComics();
    const { token } = await comics.open(join(folder, 'big.cbz'));
    await assert.rejects(comics.page(token, 0), (e) => e instanceof PageError && e.status === 413);
  });
});

test('a page that will not unpack is a 500 with the reason', async () => {
  await withFolder(async (folder) => {
    await writeFile(join(folder, 'a.cbz'), comicFile([{ name: '1.jpg', data: 'xx', method: 99 }]));
    const comics = new LocalComics();
    const { token } = await comics.open(join(folder, 'a.cbz'));
    await assert.rejects(comics.page(token, 0), (e) => e instanceof PageError && e.status === 500 && /method 99/.test(e.message));
  });
});

// --- the two protocols ---

const TOKEN = `c${'ab'.repeat(16)}`;

test('only the exact shapes are pages', () => {
  assert.deepEqual(parseServerUrl('dgb-server://page/12/3'), { issue: 12, page: 3 });
  assert.deepEqual(parseServerUrl('dgb-server://page/1/0'), { issue: 1, page: 0 });
  assert.deepEqual(parseLocalUrl(`dgb-local://${TOKEN}/0`), { token: TOKEN, page: 0 });
  assert.deepEqual(parseLocalUrl(`dgb-local://${TOKEN}/41`), { token: TOKEN, page: 41 });

  for (const bad of [
    'dgb-server://page/12',
    'dgb-server://page/12/3/',
    'dgb-server://page/12/3/4',
    'dgb-server://page/12/-1',
    'dgb-server://page/12/03',
    'dgb-server://page/12/3?x=1',
    'dgb-server://page/12/3#x',
    'dgb-server://page/1e3/3',
    'dgb-server://page/12/9999999999999999',
    'dgb-server://cover/12/3',
    'dgb-server://page:80/12/3',
    'dgb-server://me:pw@page/12/3',
    'dgb-server://other/page/12/3',
    'dgb-server://page/12/../3',
    'dgb-server:///page/12/3',
    'dgb-local://page/12/3',
    'http://page/12/3',
    'file:///C:/page/12/3',
    'not a url',
  ]) {
    assert.equal(parseServerUrl(bad), null, bad);
  }
  for (const bad of [
    `dgb-local://${TOKEN}`,
    `dgb-local://${TOKEN}/`,
    `dgb-local://${TOKEN}/0/1`,
    `dgb-local://${TOKEN}/0?x`,
    `dgb-local://${TOKEN.toUpperCase()}/0`,
    `dgb-local://${TOKEN}0/0`,
    `dgb-local://${TOKEN.slice(1)}/0`,
    `dgb-local://${'ab'.repeat(16)}/0`, // no leading letter: a host of digits would be read as an IP address
    'dgb-local://C:/Users/me/comic.cbz/0',
    `dgb-server://${TOKEN}/0`,
  ]) {
    assert.equal(parseLocalUrl(bad), null, bad);
  }
});

test('a local page is answered with its bytes, its type and no caching', async () => {
  await withFolder(async (folder) => {
    await writeFile(join(folder, 'a.cbz'), comicFile([{ name: '1.png', data: 'png-bytes' }]));
    const comics = new LocalComics();
    const { token } = await comics.open(join(folder, 'a.cbz'));
    const response = await localPageResponse({ url: `dgb-local://${token}/0`, method: 'GET' }, comics);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('content-type'), 'image/png');
    assert.equal(response.headers.get('content-length'), String('png-bytes'.length));
    assert.equal(response.headers.get('cache-control'), 'no-store');
    assert.equal(response.headers.get('x-content-type-options'), 'nosniff');
    assert.equal(await response.text(), 'png-bytes');

    const missing = await localPageResponse({ url: `dgb-local://c${'0'.repeat(32)}/0`, method: 'GET' }, comics);
    assert.equal(missing.status, 404);
    assert.equal(missing.headers.get('content-type'), 'text/plain; charset=utf-8');
    assert.equal((await localPageResponse({ url: `dgb-local://${token}/0`, method: 'POST' }, comics)).status, 405);
    assert.equal((await localPageResponse({ url: 'dgb-local://C:/secret.txt/0', method: 'GET' }, comics)).status, 404);
  });
});

test('a server page is answered through the saved server, and trouble reaches the window as a status', async (t) => {
  const fake = await comicServer(2);
  t.after(() => stop(fake));
  const pages = new ServerPages({ getServer: () => fake.origin });
  const ok = await serverPageResponse({ url: 'dgb-server://page/7/1', method: 'GET' }, pages);
  assert.equal(ok.status, 200);
  assert.equal(ok.headers.get('content-type'), 'image/png');
  assert.equal(await ok.text(), 'page-1');
  assert.equal((await serverPageResponse({ url: 'dgb-server://page/7/5', method: 'GET' }, pages)).status, 404);
  assert.equal((await serverPageResponse({ url: 'dgb-server://page/7/1', method: 'DELETE' }, pages)).status, 405);
  assert.equal((await serverPageResponse({ url: 'dgb-server://elsewhere/7/1', method: 'GET' }, pages)).status, 404);
  const none = new ServerPages({ getServer: () => null });
  assert.equal((await serverPageResponse({ url: 'dgb-server://page/7/1', method: 'GET' }, none)).status, 404);
  const down = new ServerPages({ getServer: () => 'http://127.0.0.1:1' });
  assert.equal((await serverPageResponse({ url: 'dgb-server://page/7/1', method: 'GET' }, down)).status, 502);
});

test('both schemes are registered as standard and secure, and handled', () => {
  const registered: unknown[] = [];
  const handled: string[] = [];
  const fake = {
    registerSchemesAsPrivileged: (schemes: unknown) => void registered.push(schemes),
    handle: (scheme: string) => void handled.push(scheme),
  };
  registerPageSchemes(fake);
  handlePageSchemes(fake, new ServerPages({ getServer: () => null }), new LocalComics());
  assert.deepEqual(registered, [
    [
      { scheme: 'dgb-server', privileges: { standard: true, secure: true, supportFetchAPI: true } },
      { scheme: 'dgb-local', privileges: { standard: true, secure: true, supportFetchAPI: true } },
    ],
  ]);
  assert.deepEqual(handled, ['dgb-server', 'dgb-local']);
});
