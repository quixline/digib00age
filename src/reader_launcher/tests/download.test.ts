import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, utimesSync, writeFileSync } from 'node:fs';
import { createServer, type ServerResponse } from 'node:http';
import type { AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import type { TestContext } from 'node:test';
import {
  cleanOldDownloads,
  downloadIssue,
  downloadsFolder,
  fetchIssue,
  removeDownload,
  safeFileName,
} from '../src/main/download.ts';
import { pingServer as testServer, useFetch } from '../../electron_shared/server-request.ts';

const CBZ = 'application/vnd.comicbook+zip';
const bytes = Buffer.from(Array.from({ length: 5000 }, (_, i) => i % 256));
const alpha = { series: 'Alpha', number: '1', currentPage: 0 };
const ignore = () => {};

function sendComic(res: ServerResponse, type = CBZ, body: Buffer = bytes, headers: Record<string, string> = {}): void {
  res.writeHead(200, { 'content-type': type, 'content-length': body.length, ...headers });
  res.end(body);
}

async function serve(t: TestContext, handle: (path: string, res: ServerResponse) => void): Promise<string> {
  const server = createServer((req, res) => handle(req.url!, res));
  await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
  t.after(() => {
    server.closeAllConnections();
    server.close();
  });
  return `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
}

async function closedPort(): Promise<string> {
  const server = createServer();
  await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
  const port = (server.address() as AddressInfo).port;
  await new Promise((done) => server.close(done));
  return `http://127.0.0.1:${port}`;
}

function scratch(t: TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), 'db00-download-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

test('saves a CBZ with the same bytes and reports progress', async (t) => {
  const paths: string[] = [];
  const server = await serve(t, (path, res) => {
    paths.push(path);
    sendComic(res);
  });
  const dir = scratch(t);
  const progress: [number, number | null][] = [];

  const { file, reused } = await downloadIssue(server, 7, alpha, dir, (received, total) => progress.push([received, total]));

  assert.equal(reused, false);
  assert.deepEqual(paths, ['/api/issue/7/download']);
  assert.equal(basename(file), 'Alpha 1.cbz');
  assert.equal(dirname(dirname(file)), dir);
  assert.deepEqual(readFileSync(file), bytes);
  assert.deepEqual(readdirSync(dirname(file)).filter((name) => !name.startsWith('.')), ['Alpha 1.cbz']);
  assert.deepEqual(progress.at(-1), [5000, 5000]);
});

test('saves a CBR as .cbr, each comic in its own folder', async (t) => {
  const server = await serve(t, (_, res) => sendComic(res, 'application/x-cbr'));
  const dir = scratch(t);

  const first = (await downloadIssue(server, 1, alpha, dir, ignore)).file;
  const second = (await downloadIssue(server, 2, alpha, dir, ignore)).file;

  assert.equal(basename(first), 'Alpha 1.cbr');
  assert.notEqual(dirname(first), dirname(second));
});

test('keeps nothing when the download is refused or goes wrong', async (t) => {
  const server = await serve(t, (path, res) => {
    const id = path.split('/')[3];
    if (id === '1') return sendComic(res, 'text/html');
    if (id === '2') return void res.writeHead(404).end();
    if (id === '3') return void res.writeHead(302, { location: '/api/issue/9/download' }).end();
    if (id === '4') return sendComic(res);
    if (id === '5') {
      // no declared length, so only counting the bytes can catch it
      res.writeHead(200, { 'content-type': CBZ });
      res.write(bytes);
      return void setTimeout(() => res.end(), 20);
    }
    if (id === '6') {
      res.writeHead(200, { 'content-type': CBZ, 'content-length': 100 });
      res.write(bytes.subarray(0, 10));
      return void setTimeout(() => res.destroy(), 20);
    }
    sendComic(res);
  });
  const dir = scratch(t);
  const cases: [number, number | undefined, RegExp][] = [
    [1, undefined, /didn't send a comic/],
    [2, undefined, /couldn't find that comic/],
    [3, undefined, /redirect/],
    [4, 10, /larger than/],
    [5, 10, /larger than/],
    [6, undefined, /stopped before it finished/],
  ];

  for (const [id, maxBytes, message] of cases) {
    await assert.rejects(downloadIssue(server, id, alpha, dir, ignore, maxBytes), message, `issue ${id}`);
    assert.deepEqual(readdirSync(dir), [], `issue ${id}`);
  }
});

test('gives up when the server stops sending', async (t) => {
  const server = await serve(t, (_, res) => {
    res.writeHead(200, { 'content-type': CBZ, 'content-length': 100 });
    res.write(bytes.subarray(0, 10));
  });
  const dir = scratch(t);

  await assert.rejects(downloadIssue(server, 1, alpha, dir, ignore, undefined, 200), /stopped before it finished/);
  assert.deepEqual(readdirSync(dir), []);
});

test('says which server did not answer', async (t) => {
  const server = await closedPort();
  const dir = scratch(t);

  await assert.rejects(downloadIssue(server, 1, alpha, dir, ignore), { message: `The server at ${server} didn't answer.` });
  await assert.rejects(fetchIssue(server, 1), { message: `The server at ${server} didn't answer.` });
});

test('reads the series, number and page of an issue', async (t) => {
  const server = await serve(t, (path, res) => {
    if (path !== '/api/issue/12') return void res.writeHead(404).end();
    res.end(JSON.stringify({ id: 12, series: 'Alpha', number: null, current_page: 4, title: 'x' }));
  });

  assert.deepEqual(await fetchIssue(server, 12), { series: 'Alpha', number: null, currentPage: 4 });
  await assert.rejects(fetchIssue(server, 13), /couldn't find that comic/);
});

test('refuses issue details that are not from a library', async (t) => {
  const server = await serve(t, (_, res) => res.end('<html>router login</html>'));

  await assert.rejects(fetchIssue(server, 1), /didn't send the comic's details/);
});

test('tests whether a server is a library that answers', async (t) => {
  const server = await serve(t, (path, res) => {
    if (path !== '/api/ping') return void res.writeHead(404).end();
    res.end(JSON.stringify({ status: 'ok' }));
  });
  const other = await serve(t, (_, res) => res.writeHead(404).end());

  assert.equal(await testServer(server), true);
  assert.equal(await testServer(other), false);
  assert.equal(await testServer(await closedPort()), false);
});

test('names the file after the comic, safely on Windows and Linux', () => {
  assert.equal(safeFileName('Alpha', '1', '.cbz'), 'Alpha 1.cbz');
  assert.equal(safeFileName('Alpha', null, '.cbr'), 'Alpha.cbr');
  assert.doesNotMatch(safeFileName('A: B? / "C" <D>|*\\', '2', '.cbz'), /[<>:"/\\|?*]/);
  assert.equal(safeFileName('CON', null, '.cbz'), '_CON.cbz');
  assert.equal(safeFileName('..', null, '.cbz'), 'comic.cbz');
  assert.ok(safeFileName('x'.repeat(400), '1', '.cbz').length <= 124);
  assert.equal(safeFileName('Astérix', '3', '.cbz'), 'Astérix 3.cbz');
  // Linux limits a name to 255 bytes, not characters
  assert.ok(Buffer.byteLength(safeFileName('€'.repeat(200), '1', '.cbz')) <= 124);
});

test('removes downloads more than a day old', async (t) => {
  const dir = scratch(t);
  const old = join(dir, 'comic-old');
  const fresh = join(dir, 'comic-new');
  const other = join(dir, 'something-else');
  for (const folder of [old, fresh, other]) {
    mkdirSync(folder);
    writeFileSync(join(folder, 'a.cbz'), 'x');
  }
  const dayBefore = new Date(Date.now() - 25 * 60 * 60 * 1000);
  utimesSync(old, dayBefore, dayBefore);
  utimesSync(other, dayBefore, dayBefore);

  await cleanOldDownloads(dir);

  assert.equal(existsSync(old), false);
  assert.equal(existsSync(fresh), true);
  assert.equal(existsSync(other), true, 'only the app\'s own download folders are removed');
  await cleanOldDownloads(join(dir, 'not-there'));
});

test('talks to the server with the fetch it is given', async () => {
  const asked: string[] = [];
  useFetch(async (input) => {
    asked.push(String(input));
    return Response.json({ status: 'ok' });
  });
  try {
    assert.equal(await testServer('http://given:1'), true);
  } finally {
    useFetch(fetch);
  }
  assert.deepEqual(asked, ['http://given:1/api/ping']);
});

// Only the declared size is faked: nothing this big is sent.
function declaring(t: TestContext, size: number): Promise<unknown> {
  useFetch(async () => new Response('short', { headers: { 'content-type': CBZ, 'content-length': String(size) } }));
  t.after(() => useFetch(fetch));
  return downloadIssue('http://library:1', 1, alpha, scratch(t), ignore);
}

test('a comic of 3 GB is within the limit', async (t) => {
  // It gets as far as downloading, and fails only because the body is short.
  await assert.rejects(declaring(t, 3 * 1024 ** 3), /stopped before it finished/);
});

test('a comic over 4 GB is refused', async (t) => {
  await assert.rejects(declaring(t, 4 * 1024 ** 3 + 1), /larger than the 4 GB limit/);
});

test('tidies downloads more than a day old before each new download', async (t) => {
  const server = await serve(t, (_, res) => sendComic(res));
  const dir = scratch(t);
  const old = join(dir, 'comic-old');
  mkdirSync(old);
  writeFileSync(join(old, 'a.cbz'), 'x');
  const dayBefore = new Date(Date.now() - 25 * 60 * 60 * 1000);
  utimesSync(old, dayBefore, dayBefore);

  const { file } = await downloadIssue(server, 1, alpha, dir, ignore);

  assert.equal(existsSync(old), false);
  assert.equal(existsSync(file), true);
});

test('downloads go in a per-user cache folder on Linux and the temp folder elsewhere', () => {
  const linux = { platform: 'linux', temp: '/tmp', home: '/home/a' } as const;
  assert.equal(downloadsFolder({ ...linux, env: {} }), join('/home/a', '.cache', 'digib00age-reader'));
  assert.equal(
    downloadsFolder({ ...linux, env: { XDG_CACHE_HOME: '/x/cache' } }),
    join('/x/cache', 'digib00age-reader'),
  );
  assert.equal(
    downloadsFolder({ platform: 'win32', temp: 'C:\\Temp', home: 'C:\\Users\\a', env: {} }),
    join('C:\\Temp', 'digib00age-reader'),
  );
});

// --- BUG-081: a comic read again is not downloaded again, and copies do not pile up ---

const v1 = { etag: '"v1"', 'last-modified': 'Sat, 12 Dec 2026 10:00:00 GMT' };
const folders = (dir: string) => readdirSync(dir).filter((name) => name.startsWith('comic-'));

async function countingServer(t: TestContext, headers: () => Record<string, string>, body: () => Buffer = () => bytes) {
  const seen: string[] = [];
  const server = await serve(t, (path, res) => {
    seen.push(path);
    sendComic(res, CBZ, body(), headers());
  });
  return { server, seen };
}

test('reading the same comic again opens the copy kept, with no second download and no second folder', async (t) => {
  const { server } = await countingServer(t, () => v1);
  const dir = scratch(t);
  const first = await downloadIssue(server, 7, alpha, dir, ignore);
  const progress: number[] = [];

  const second = await downloadIssue(server, 7, alpha, dir, (received) => progress.push(received));
  const third = await downloadIssue(server, 7, alpha, dir, ignore);

  assert.equal(first.reused, false);
  assert.equal(second.reused, true);
  assert.equal(third.reused, true);
  assert.equal(second.file, first.file);
  assert.deepEqual(progress, [], 'nothing was downloaded');
  assert.equal(folders(dir).length, 1);
  assert.deepEqual(readFileSync(second.file), bytes);
});

test('a comic changed on the server is downloaded again, into the same folder', async (t) => {
  let headers: Record<string, string> = v1;
  let body = bytes;
  const { server } = await countingServer(t, () => headers, () => body);
  const dir = scratch(t);
  const first = await downloadIssue(server, 7, alpha, dir, ignore);

  headers = { etag: '"v2"', 'last-modified': 'Sun, 13 Dec 2026 10:00:00 GMT' };
  body = Buffer.from(Array.from({ length: 6000 }, (_, i) => (i * 7) % 256));
  const second = await downloadIssue(server, 7, alpha, dir, ignore);

  assert.equal(second.reused, false);
  assert.equal(second.file, first.file);
  assert.deepEqual(readFileSync(second.file), body);
  assert.equal(folders(dir).length, 1);
  // and the new copy is the one kept from now on
  assert.equal((await downloadIssue(server, 7, alpha, dir, ignore)).reused, true);
});

test('a server that sends nothing to tell a changed comic by is downloaded every time', async (t) => {
  const { server } = await countingServer(t, () => ({}));
  const dir = scratch(t);

  await downloadIssue(server, 7, alpha, dir, ignore);
  const second = await downloadIssue(server, 7, alpha, dir, ignore);

  assert.equal(second.reused, false);
  assert.equal(folders(dir).length, 1);
});

test('a kept copy that is not the size it was is not trusted', async (t) => {
  const { server } = await countingServer(t, () => v1);
  const dir = scratch(t);
  const first = await downloadIssue(server, 7, alpha, dir, ignore);
  writeFileSync(first.file, bytes.subarray(0, 100)); // damaged since

  const second = await downloadIssue(server, 7, alpha, dir, ignore);

  assert.equal(second.reused, false);
  assert.deepEqual(readFileSync(second.file), bytes);
});

test('a file with no record of where it came from is not taken for a kept copy', async (t) => {
  const { server } = await countingServer(t, () => v1);
  const dir = scratch(t);
  const first = await downloadIssue(server, 7, alpha, dir, ignore);
  rmSync(join(dirname(first.file), '.digib00age.json')); // an unfinished download leaves no record

  assert.equal((await downloadIssue(server, 7, alpha, dir, ignore)).reused, false);
});

test('two comics, or the same number on two servers, never share a folder', async (t) => {
  const { server } = await countingServer(t, () => v1);
  const other = await countingServer(t, () => v1);
  const dir = scratch(t);

  const a = await downloadIssue(server, 1, alpha, dir, ignore);
  const b = await downloadIssue(server, 2, alpha, dir, ignore);
  const c = await downloadIssue(other.server, 1, alpha, dir, ignore);

  assert.equal(new Set([dirname(a.file), dirname(b.file), dirname(c.file)]).size, 3);
  assert.equal(c.reused, false);
  assert.equal(folders(dir).length, 3);
});

test('a copy that a reader has open is left alone, and the new one goes in a folder beside it', async (t) => {
  let headers: Record<string, string> = v1;
  const { server } = await countingServer(t, () => headers);
  const dir = scratch(t);
  const first = await downloadIssue(server, 7, alpha, dir, ignore);

  headers = { etag: '"v2"' };
  // Windows refuses to replace a file that is open.
  const busy = async (from: string, to: string) => {
    if (to === first.file) throw Object.assign(new Error('EBUSY: resource busy or locked'), { code: 'EBUSY' });
    return (await import('node:fs/promises')).rename(from, to);
  };
  const second = await downloadIssue(server, 7, alpha, dir, ignore, undefined, undefined, busy);

  assert.equal(second.reused, false);
  assert.notEqual(dirname(second.file), dirname(first.file));
  assert.deepEqual(readFileSync(first.file), bytes, 'the open copy is untouched');
  assert.equal(folders(dir).length, 2);
  // the next Read finds the new copy, not the old one
  const third = await downloadIssue(server, 7, alpha, dir, ignore);
  assert.equal(third.reused, true);
  assert.equal(third.file, second.file);
});

test('a download that fails leaves the copy already kept', async (t) => {
  let fail = false;
  let headers: Record<string, string> = v1;
  const server = await serve(t, (_, res) => {
    if (fail) return void res.writeHead(200, { 'content-type': CBZ, 'content-length': 100, ...headers }).end(bytes.subarray(0, 10)) ;
    sendComic(res, CBZ, bytes, headers);
  });
  const dir = scratch(t);
  const first = await downloadIssue(server, 7, alpha, dir, ignore);

  fail = true;
  headers = { etag: '"v2"' };
  await assert.rejects(downloadIssue(server, 7, alpha, dir, ignore), /stopped before it finished/);

  assert.deepEqual(readFileSync(first.file), bytes);
  assert.deepEqual(readdirSync(dirname(first.file)).filter((name) => name.endsWith('.part')), []);
});

test('opening a kept copy counts as using it, so the daily tidy leaves it', async (t) => {
  const { server } = await countingServer(t, () => v1);
  const dir = scratch(t);
  const first = await downloadIssue(server, 7, alpha, dir, ignore);
  const dayBefore = new Date(Date.now() - 25 * 60 * 60 * 1000);
  utimesSync(dirname(first.file), dayBefore, dayBefore);

  await downloadIssue(server, 7, alpha, dir, ignore); // reused
  await cleanOldDownloads(dir);

  assert.equal(existsSync(first.file), true);
});

test('removes one download folder, and nothing that is not its own', async (t) => {
  const dir = scratch(t);
  const mine = join(dir, 'comic-1');
  const other = join(dir, 'something-else');
  for (const folder of [mine, other]) {
    mkdirSync(folder);
    writeFileSync(join(folder, 'a.cbz'), 'x');
  }

  await removeDownload(join(mine, 'a.cbz'));
  await removeDownload(join(other, 'a.cbz'));
  await removeDownload(join(dir, 'comic-gone', 'a.cbz'));

  assert.equal(existsSync(mine), false);
  assert.equal(existsSync(other), true);
});

// --- BUG-086: the reader is told which server a download came from ---

const recordOf = (file: string) => JSON.parse(readFileSync(join(dirname(file), '.digib00age.json'), 'utf8')) as { server?: string };

test('the record beside a download says which server it came from', async (t) => {
  const { server } = await countingServer(t, () => v1);
  const { file } = await downloadIssue(server, 7, alpha, scratch(t), ignore);
  assert.equal(recordOf(file).server, server);
});

test('a copy kept from before the server was noted has it added when it is read again', async (t) => {
  const { server } = await countingServer(t, () => v1);
  const dir = scratch(t);
  const { file } = await downloadIssue(server, 7, alpha, dir, ignore);
  const { server: _, ...old } = recordOf(file);
  writeFileSync(join(dirname(file), '.digib00age.json'), JSON.stringify(old));

  const again = await downloadIssue(server, 7, alpha, dir, ignore);

  assert.equal(again.reused, true);
  assert.equal(recordOf(file).server, server);
});
