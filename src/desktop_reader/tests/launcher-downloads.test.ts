// Comics the Reader Launcher downloads for the reader are temporary, so they are read and their place kept but never
// listed (BUG-085). The paths are built with the Launcher's own code, so the two apps can't drift apart unnoticed.
import { test } from 'node:test';
import type { TestContext } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import { join } from 'node:path';
import { comicFolderName, downloadIssue, downloadsFolder, safeFileName } from '../../reader_launcher/src/main/download.ts';
import { DeviceStore } from '../src/main/library/device-store.ts';
import { FileDetailsReader } from '../src/main/library/file-details.ts';
import { FolderService } from '../src/main/library/folder-service.ts';
import { isLauncherDownload, launcherServer, serverToOffer } from '../src/main/library/launcher-downloads.ts';
import { LocalLibrary } from '../src/main/library/local-library.ts';
import { canonicalPath } from '../src/main/library/location.ts';
import { openPlace, savePage } from '../src/main/library/places.ts';
import { buildZip } from './support/zip-builder.ts';

const folder = comicFolderName('http://localhost:9800', 20);
const name = safeFileName('The White Room', null, '.cbz');

function scratch(t: TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), 'db00-reader-launcher-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

function comicAt(dir: string, file: string): string {
  mkdirSync(dir, { recursive: true });
  const path = join(dir, file);
  writeFileSync(path, buildZip([{ name: '1.jpg', data: `${file} one`, method: 8 }, { name: '2.jpg', data: `${file} two`, method: 8 }]));
  return path;
}

function library(store: DeviceStore, dir: string): LocalLibrary {
  const folders = new FolderService(store, { onChange: () => {} });
  const details = new FileDetailsReader(store, { makeCover: async () => null });
  return new LocalLibrary(store, folders, details, { onChange: () => {} });
}

test('a Launcher download is told by where it is, on Windows and on Linux', () => {
  const windows = downloadsFolder({ platform: 'win32', temp: 'C:\\Users\\a\\AppData\\Local\\Temp', home: 'C:\\Users\\a', env: {} });
  const linux = downloadsFolder({ platform: 'linux', temp: '/tmp', home: '/home/a', env: {} });
  const xdg = downloadsFolder({ platform: 'linux', temp: '/tmp', home: '/home/a', env: { XDG_CACHE_HOME: '/data/cache' } });
  for (const base of [windows, linux, xdg]) {
    assert.ok(isLauncherDownload(join(base, folder, name)), base);
    assert.ok(isLauncherDownload(join(base, `${folder}-2`, name)), 'a copy beside one a reader held open');
  }
  // As Windows writes it, whatever this test runs on; and a folder from before one comic had one folder.
  assert.ok(isLauncherDownload('C:\\Users\\a\\AppData\\Local\\Temp\\digib00age-reader\\comic-Ab3xQ9\\x.cbz'));
});

test('anything else is an ordinary comic', () => {
  for (const path of [
    'C:\\Comics\\a.cbz',
    '/home/a/comics/digib00age-reader/a.cbz',
    '/home/a/comic-archive/a.cbz',
    '/home/a/digib00age-reader/comic-1/extra/a.cbz',
    '/home/a/my-digib00age-reader/comic-1/a.cbz',
  ]) {
    assert.ok(!isLauncherDownload(path), path);
  }
});

test('opening a Launcher download does not list it; a comic of one\'s own is listed as before', async (t) => {
  const dir = scratch(t);
  const store = new DeviceStore(':memory:');
  const downloaded = comicAt(join(dir, 'digib00age-reader', folder), name);
  const own = comicAt(join(dir, 'comics'), 'own.cbz');

  const result = await library(store, dir).listOpened([downloaded, own]);

  assert.deepEqual(store.opened().map((f) => f.location), [await canonicalPath(own)]);
  assert.equal(result.added, 1);
});

test('Launcher downloads listed by an earlier version are taken off the list, and their place is kept', async (t) => {
  const dir = scratch(t);
  const store = new DeviceStore(':memory:');
  const gone = join(dir, 'digib00age-reader', folder, name); // already tidied away by the Launcher
  const own = join(dir, 'comics', 'own.cbz');
  store.addOpened({ location: gone, name, addedAt: 1 });
  store.addOpened({ location: own, name: 'own.cbz', addedAt: 2 });
  const identity = { fingerprint: 'b'.repeat(64), name, location: gone, pageCount: 150 };
  savePage(store, openPlace(store, identity, new Date()).comic, 72, new Date());

  library(store, dir);

  assert.deepEqual(store.opened().map((f) => f.location), [own]);
  assert.equal(store.findComic(identity.fingerprint)?.currentPage, 72);
});

// --- BUG-086: a reader that isn't connected to the server a download came from says so ---

// A download made by the Launcher's own code from a stand-in server, so what it writes is what is read here.
async function launcherDownload(t: TestContext) {
  const bytes = Buffer.from('not really a zip');
  const server = createServer((_request, response) => {
    response.writeHead(200, { 'Content-Type': 'application/vnd.comicbook+zip', 'Content-Length': String(bytes.length), ETag: '"1"' }).end(bytes);
  });
  await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
  t.after(() => {
    server.closeAllConnections();
    server.close();
  });
  const origin = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  const root = join(scratch(t), 'digib00age-reader');
  const { file } = await downloadIssue(origin, 20, { series: 'The White Room', number: null, currentPage: 0 }, root, () => {});
  return { origin, root, file };
}

test('the server a Launcher download came from is read from the record beside it', async (t) => {
  const { origin, root, file } = await launcherDownload(t);
  assert.equal(await launcherServer(file, root), origin);
});

test('only a file in the Launcher\'s own downloads folder, with a record naming a plain server address, counts', async (t) => {
  const { root, file } = await launcherDownload(t);
  // The same layout somewhere else (an archive someone unpacked) is not the Launcher's.
  const elsewhere = comicAt(join(scratch(t), 'digib00age-reader', folder), name);
  writeFileSync(join(elsewhere, '..', '.digib00age.json'), JSON.stringify({ server: 'http://elsewhere:9800' }));
  assert.equal(await launcherServer(elsewhere, root), null);
  assert.equal(await launcherServer(join(root, folder, 'no-record.cbz'), root), null);
  for (const server of ['http://a:9800/path', 'ftp://a', 'http://user:pw@a:9800', 'a:9800', 7, undefined]) {
    writeFileSync(join(file, '..', '.digib00age.json'), JSON.stringify({ server }));
    assert.equal(await launcherServer(file, root), null, String(server));
  }
});

test('connecting is offered with no server set, or with one set that does not have the comic', () => {
  const from = 'http://192.168.0.190:9800';
  assert.equal(serverToOffer(from, null, undefined), from);
  assert.equal(serverToOffer(from, 'http://192.168.0.151:9800', null), from);
  // The same server, or the same library under another address, or one that couldn't be asked: nothing to say.
  assert.equal(serverToOffer(from, from, null), null);
  assert.equal(serverToOffer(from, 'http://localhost:9800', 20), null);
  assert.equal(serverToOffer(from, 'http://192.168.0.151:9800', undefined), null);
  assert.equal(serverToOffer(null, null, undefined), null);
});
