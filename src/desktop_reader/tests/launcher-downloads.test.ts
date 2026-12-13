// Comics the Reader Launcher downloads for the reader are temporary, so they are read and their place kept but never
// listed (BUG-085). The paths are built with the Launcher's own code, so the two apps can't drift apart unnoticed.
import { test } from 'node:test';
import type { TestContext } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { comicFolderName, downloadsFolder, safeFileName } from '../../reader_launcher/src/main/download.ts';
import { DeviceStore } from '../src/main/library/device-store.ts';
import { FileDetailsReader } from '../src/main/library/file-details.ts';
import { FolderService } from '../src/main/library/folder-service.ts';
import { isLauncherDownload } from '../src/main/library/launcher-downloads.ts';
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
