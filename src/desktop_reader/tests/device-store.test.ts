// The device library's database (v2.12 Item 6, step 1).
import { test } from 'node:test';
import type { TestContext } from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DeviceStore, OPENED_LIMIT, SCHEMA_VERSION, turnedTo } from '../src/main/library/device-store.ts';
import type { DeviceComic, FoundFile } from '../src/main/library/device-store.ts';

function dbFile(t: TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), 'db00-reader-store-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return join(dir, 'device-library.db');
}

const comic = (over: Partial<DeviceComic> = {}): DeviceComic => ({
  fingerprint: 'f'.repeat(64),
  name: 'Saltmarsh 02.cbz',
  location: 'D:\\Comics\\Saltmarsh 02.cbz',
  pageCount: 24,
  currentPage: 0,
  status: 'unread',
  lastReadAt: null,
  ...over,
});

const found = (name: string, path = ''): FoundFile => ({ location: `/c/${path}/${name}`, name, path, size: 10, modified: 5 });

test('a new database has the mobile schema: seven tables, version 5', () => {
  const store = new DeviceStore(':memory:');
  assert.equal(store.schemaVersion, SCHEMA_VERSION);
  assert.equal(SCHEMA_VERSION, 5);
  store.close();
});

test("a version 4 database gains the ComicInfo column, and its details say they weren't looked at for one (v2.18 Item 6)", (t) => {
  const file = dbFile(t);
  const old = new DatabaseSync(file);
  old.exec('CREATE TABLE file_details (location TEXT PRIMARY KEY, size INTEGER, stamp INTEGER, page_count INTEGER, fingerprint TEXT, cover_path TEXT)');
  old.exec("INSERT INTO file_details VALUES ('/a.cbz', 10, 5, 3, 'fp', '/covers/fp.png')");
  old.exec('PRAGMA user_version = 4');
  old.close();
  const store = new DeviceStore(file);
  assert.equal(store.schemaVersion, 5);
  assert.equal(store.details('/a.cbz')?.comicInfoRead, false);
  const info = { series: 'Judge Dredd', number: '1', title: null, volume: null, publisher: 'Rebellion', year: 2016, format: null, genres: ['Action'], writer: null, artist: null, summary: null, ageRating: null, language: null, pageCount: null };
  store.saveDetails({ ...store.details('/a.cbz')!, comicInfo: info, comicInfoRead: true });
  assert.deepEqual(store.details('/a.cbz')?.comicInfo, info);
  store.saveDetails({ ...store.details('/a.cbz')!, comicInfo: null, comicInfoRead: true });
  assert.equal(store.details('/a.cbz')?.comicInfoRead, true, 'looked at, and there was none');
  store.close();
});

test('the tables hold what the mobile app keeps (checked on a real file)', (t) => {
  const file = dbFile(t);
  new DeviceStore(file).close();
  const db = new DatabaseSync(file);
  const tables = (db.prepare("SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name").all() as { name: string }[]).map((r) => r.name);
  assert.deepEqual(tables, ['comics', 'file_details', 'file_matches', 'folder_files', 'folders', 'match_state', 'opened_files', 'server_issues']);
  // match_state is this app's own (which server the answers came from); the other seven are the mobile app's.
  const columns = (table: string) => (db.prepare(`PRAGMA table_info(${table})`).all() as { name: string }[]).map((r) => r.name);
  assert.deepEqual(columns('comics'), ['fingerprint', 'name', 'location', 'page_count', 'current_page', 'status', 'last_read_at']);
  assert.deepEqual(columns('folder_files'), ['location', 'tree', 'name', 'path', 'size', 'modified']);
  assert.deepEqual(columns('file_details'), ['location', 'size', 'stamp', 'page_count', 'fingerprint', 'cover_path', 'comic_info']);
  db.close();
});

test('a database is kept between runs', (t) => {
  const file = dbFile(t);
  const first = new DeviceStore(file);
  first.saveComic(comic({ currentPage: 7, status: 'reading' }));
  first.close();
  const second = new DeviceStore(file);
  assert.equal(second.findComic('f'.repeat(64))?.currentPage, 7);
  second.close();
});

test("a database made by a newer app is refused, not read as if it were this one's", (t) => {
  const file = dbFile(t);
  const db = new DatabaseSync(file);
  db.exec('PRAGMA user_version = 9');
  db.close();
  assert.throws(() => new DeviceStore(file), /newer version/);
});

test('a place is found by fingerprint and replaced by the same fingerprint', () => {
  const store = new DeviceStore(':memory:');
  assert.equal(store.findComic('f'.repeat(64)), null);
  store.saveComic(comic());
  store.saveComic(comic({ currentPage: 3, status: 'reading', location: 'E:\\moved\\Saltmarsh 02.cbz' }));
  const all = store.allComics();
  assert.equal(all.size, 1);
  assert.equal(all.get('f'.repeat(64))?.location, 'E:\\moved\\Saltmarsh 02.cbz');
  assert.equal(all.get('f'.repeat(64))?.currentPage, 3);
});

test('turning to a page makes a comic reading, and the last page makes it read', () => {
  const at = new Date('2026-12-12T10:00:00Z');
  const mid = turnedTo(comic(), 5, at);
  assert.equal(mid.status, 'reading');
  assert.equal(mid.currentPage, 5);
  assert.equal(mid.lastReadAt, '2026-12-12T10:00:00.000Z');
  assert.equal(turnedTo(comic(), 23, at).status, 'read');
});

test('opened files list newest first, a file opened again moves to the top, and only 100 stay', () => {
  const store = new DeviceStore(':memory:');
  store.addOpened({ location: '/a.cbz', name: 'a.cbz', addedAt: 1 });
  store.addOpened({ location: '/b.cbz', name: 'b.cbz', addedAt: 2 });
  store.addOpened({ location: '/a.cbz', name: 'a.cbz', addedAt: 3 });
  assert.deepEqual(
    store.opened().map((f) => f.name),
    ['a.cbz', 'b.cbz'],
  );
  for (let i = 0; i < OPENED_LIMIT + 5; i++) store.addOpened({ location: `/n${i}.cbz`, name: `n${i}.cbz`, addedAt: 10 + i });
  const list = store.opened();
  assert.equal(list.length, OPENED_LIMIT);
  assert.equal(list[0].name, `n${OPENED_LIMIT + 4}.cbz`);
  assert.ok(!list.some((f) => f.name === 'a.cbz'), 'the oldest were let go');
});

test('letting go of an opened file takes what was read from it, unless a folder lists it too', () => {
  const store = new DeviceStore(':memory:');
  store.addFolder({ tree: '/c', name: 'c', addedAt: 1 });
  store.replaceFolderFiles('/c', [found('in-folder.cbz')]);
  const details = (location: string) => ({ location, size: 1, stamp: 1, pageCount: 2, fingerprint: 'x', coverPath: null });
  store.addOpened({ location: '/c//in-folder.cbz', name: 'in-folder.cbz', addedAt: 1 });
  store.addOpened({ location: '/alone.cbz', name: 'alone.cbz', addedAt: 2 });
  store.saveDetails(details('/c//in-folder.cbz'));
  store.saveDetails(details('/alone.cbz'));
  store.clearOpened();
  assert.equal(store.opened().length, 0);
  assert.equal(store.details('/alone.cbz'), null);
  assert.notEqual(store.details('/c//in-folder.cbz'), null);
});

test('details are saved by location and replaced', () => {
  const store = new DeviceStore(':memory:');
  store.saveDetails({ location: '/a.cbz', size: 10, stamp: 5, pageCount: 3, fingerprint: 'fp', coverPath: '/covers/fp.png' });
  store.saveDetails({ location: '/a.cbz', size: 11, stamp: 6, pageCount: 3, fingerprint: 'fp', coverPath: null });
  assert.deepEqual(store.details('/a.cbz'), { location: '/a.cbz', size: 11, stamp: 6, pageCount: 3, fingerprint: 'fp', coverPath: null, comicInfo: null, comicInfoRead: true });
  assert.equal(store.allDetails().size, 1);
});

test('a folder is added once, and its listing is replaced as a whole', () => {
  const store = new DeviceStore(':memory:');
  store.addFolder({ tree: '/c', name: 'c', addedAt: 1 });
  store.addFolder({ tree: '/c', name: 'renamed', addedAt: 9 });
  assert.deepEqual(store.folders(), [{ tree: '/c', name: 'c', addedAt: 1 }]);
  store.replaceFolderFiles('/c', [found('a.cbz'), found('b.cbz', 'sub')]);
  assert.equal(store.folderFiles('/c').length, 2);
  store.replaceFolderFiles('/c', [found('b.cbz', 'sub')]);
  assert.deepEqual(
    store.folderFiles('/c').map((f) => f.name),
    ['b.cbz'],
  );
});

test("a listing for a folder that is no longer watched is ignored", () => {
  const store = new DeviceStore(':memory:');
  store.replaceFolderFiles('/gone', [found('a.cbz')]);
  assert.equal(store.folderFiles('/gone').length, 0);
});

test('a file that is no longer listed loses what was read from it, but not its place', () => {
  const store = new DeviceStore(':memory:');
  store.addFolder({ tree: '/c', name: 'c', addedAt: 1 });
  const file = found('a.cbz');
  store.replaceFolderFiles('/c', [file]);
  store.saveDetails({ location: file.location, size: 10, stamp: 5, pageCount: 3, fingerprint: 'f'.repeat(64), coverPath: null });
  store.saveComic(comic({ currentPage: 2, status: 'reading' }));
  store.replaceFolderFiles('/c', []);
  assert.equal(store.details(file.location), null);
  assert.equal(store.findComic('f'.repeat(64))?.currentPage, 2);
});

test("removing a folder forgets its listing and details but keeps every saved place", () => {
  const store = new DeviceStore(':memory:');
  store.addFolder({ tree: '/c', name: 'c', addedAt: 1 });
  store.addFolder({ tree: '/d', name: 'd', addedAt: 2 });
  const a = found('a.cbz');
  store.replaceFolderFiles('/c', [a]);
  store.replaceFolderFiles('/d', [{ ...found('b.cbz'), location: '/d/b.cbz' }]);
  store.saveDetails({ location: a.location, size: 1, stamp: 1, pageCount: 1, fingerprint: 'x', coverPath: null });
  store.saveComic(comic());
  store.removeFolder('/c');
  assert.deepEqual(
    store.folders().map((f) => f.tree),
    ['/d'],
  );
  assert.equal(store.folderFiles('/c').length, 0);
  assert.equal(store.details(a.location), null);
  assert.equal(store.folderFiles('/d').length, 1, 'another folder is untouched');
  assert.notEqual(store.findComic('f'.repeat(64)), null);
});

test('a change that fails half way is not kept', () => {
  const store = new DeviceStore(':memory:');
  store.addFolder({ tree: '/c', name: 'c', addedAt: 1 });
  store.replaceFolderFiles('/c', [found('a.cbz')]);
  // A listing with a file that can't be saved (no name): the old listing must survive whole.
  assert.throws(() => store.replaceFolderFiles('/c', [found('b.cbz'), { ...found('c.cbz'), name: null as unknown as string }]));
  assert.deepEqual(
    store.folderFiles('/c').map((f) => f.name),
    ['a.cbz'],
  );
});
