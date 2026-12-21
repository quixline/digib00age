// The list of comics on this PC, the places saved for them, covers and the command line (v2.12 Item 6, step 2).
import { test } from 'node:test';
import type { TestContext } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { LocalChange } from '../src/shared/types.ts';
import { comicInArgv } from '../src/main/library/argv.ts';
import { CoverStore, MAX_UNSHRUNK_COVER_BYTES, sniffImage } from '../src/main/library/covers.ts';
import { DeviceStore } from '../src/main/library/device-store.ts';
import type { DeviceComic } from '../src/main/library/device-store.ts';
import { FileDetailsReader } from '../src/main/library/file-details.ts';
import { FolderService } from '../src/main/library/folder-service.ts';
import { LocalLibrary } from '../src/main/library/local-library.ts';
import { buildCard, byLastRead, gatherEntries } from '../src/main/library/local-files.ts';
import { markPlace, openPlace, savePage } from '../src/main/library/places.ts';
import { localPageResponse, parseLocalCoverUrl, parseLocalUrl } from '../src/main/pages/protocols.ts';
import { LocalComics } from '../src/main/pages/local-pages.ts';
import { buildZip } from './support/zip-builder.ts';

function scratch(t: TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), 'db00-reader-library-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

const comicBytes = (seed: string, pages = 3) => buildZip(Array.from({ length: pages }, (_, i) => ({ name: `${i + 1}.jpg`, data: `${seed} page ${i + 1}`, method: 8 })));

// --- places ---

const identity = { fingerprint: 'a'.repeat(64), name: 'a.cbz', location: '/c/a.cbz', pageCount: 10 };
const at = new Date('2026-12-12T09:00:00Z');

test('a comic opened for the first time starts unread at page 1, and is kept', () => {
  const store = new DeviceStore(':memory:');
  const opened = openPlace(store, identity, at);
  assert.equal(opened.startPage, 0);
  assert.equal(opened.comic.status, 'unread');
  assert.equal(opened.comic.lastReadAt, null, 'opening is not reading');
  assert.deepEqual(store.findComic(identity.fingerprint), opened.comic);
});

test('a comic opened again resumes where it was left, with its labels refreshed', () => {
  const store = new DeviceStore(':memory:');
  const first = openPlace(store, identity, at).comic;
  savePage(store, first, 6, at);
  const again = openPlace(store, { ...identity, name: 'renamed.cbz', location: '/elsewhere/renamed.cbz' }, at);
  assert.equal(again.startPage, 6);
  assert.equal(again.comic.status, 'reading');
  assert.equal(again.comic.name, 'renamed.cbz');
  assert.equal(again.comic.location, '/elsewhere/renamed.cbz');
});

test('a finished comic reopens on its last page, and a place past the end is held to it', () => {
  const store = new DeviceStore(':memory:');
  const first = openPlace(store, identity, at).comic;
  const done = savePage(store, first, 9, at);
  assert.equal(done.status, 'read');
  assert.equal(openPlace(store, identity, at).startPage, 9);
  store.saveComic({ ...done, currentPage: 40 });
  assert.equal(openPlace(store, identity, at).startPage, 9);
});

test('a one-page comic is read on opening', () => {
  const store = new DeviceStore(':memory:');
  const opened = openPlace(store, { ...identity, pageCount: 1 }, at);
  assert.equal(opened.comic.status, 'read');
  assert.equal(opened.startPage, 0);
  assert.equal(opened.comic.lastReadAt, at.toISOString());
});

test('marking read or unread puts the place back at the first page and dates it', () => {
  const store = new DeviceStore(':memory:');
  const first = openPlace(store, identity, at).comic;
  savePage(store, first, 4, at);
  const read = markPlace(store, identity, true, at);
  assert.deepEqual([read.status, read.currentPage, read.lastReadAt], ['read', 0, at.toISOString()]);
  const unread = markPlace(store, identity, false, at);
  assert.deepEqual([unread.status, unread.currentPage], ['unread', 0]);
  // A comic never opened can be marked too.
  assert.equal(markPlace(store, { ...identity, fingerprint: 'b'.repeat(64) }, true, at).status, 'read');
});

// --- the list ---

test('a file opened on its own that a watched folder also lists shows once, as the folder\'s; an unreachable folder is left out', () => {
  const folders = [
    { tree: '/c', name: 'c', addedAt: 1 },
    { tree: '/d', name: 'd', addedAt: 2 },
  ];
  const file = (tree: string, name: string) => ({ tree, file: { location: `${tree}/${name}`, name, path: '', size: 5, modified: 9 } });
  const entries = gatherEntries(
    [
      { location: '/c/a.cbz', name: 'a.cbz', addedAt: 1 },
      { location: '/loose/z.cbz', name: 'z.cbz', addedAt: 2 },
    ],
    [file('/c', 'a.cbz'), file('/d', 'gone.cbz')],
    folders,
    (tree) => tree !== '/d',
  );
  assert.deepEqual(
    entries.map((e) => [e.location, e.folder, e.opened]),
    [
      ['/c/a.cbz', '/c', false],
      ['/loose/z.cbz', null, true],
    ],
  );
});

const lookups = (over: Partial<Parameters<typeof buildCard>[1]> = {}) => ({ details: () => null, comic: () => null, match: () => undefined, issue: () => null, checkedAt: () => null, unreachable: () => false, unreadable: () => undefined, missing: () => false, ...over });
const entry = (name: string, over = {}) => ({ location: `/c/${name}`, name, folder: '/c', path: '', size: 10, modified: 5, opened: false, ...over });
const cover = (fp: string) => `dgb-local://covers/${fp}`;

test('a card says what is known: checking, read, unreadable, a .cbr, gone', () => {
  const details = { location: '/c/a.cbz', size: 10, stamp: 5, pageCount: 24, fingerprint: 'f'.repeat(64), coverPath: '/covers/x.png' };
  const comic: DeviceComic = { fingerprint: 'f'.repeat(64), name: 'a.cbz', location: '/c/a.cbz', pageCount: 24, currentPage: 9, status: 'reading', lastReadAt: '2026-12-11T10:00:00.000Z' };

  const checking = buildCard(entry('a.cbz'), lookups(), cover);
  assert.deepEqual([checking.checking, checking.supported, checking.status, checking.cover], [true, true, null, null]);
  assert.equal(checking.title, 'a');

  const read = buildCard(entry('a.cbz'), lookups({ details: () => details, comic: () => comic }), cover);
  assert.deepEqual([read.checking, read.status, read.pageCount, read.currentPage, read.readState, read.cover], [false, 'notChecked', 24, 9, 'reading', cover('f'.repeat(64))]);

  const replaced = buildCard(entry('a.cbz', { modified: 6 }), lookups({ details: () => details }), cover);
  assert.equal(replaced.checking, true, 'details of an older copy of the file are not trusted');

  const broken = buildCard(entry('b.cbz'), lookups({ unreadable: () => 'damaged' }), cover);
  assert.deepEqual([broken.supported, broken.checking, broken.unreadable?.short, broken.status], [false, false, 'Damaged or incomplete', null]);

  const rar = buildCard(entry('c.cbr'), lookups({ unreadable: () => 'solidRar4' }), cover);
  assert.deepEqual([rar.supported, rar.unreadable?.short], [false, 'Old RAR format']);

  const unreadCbr = buildCard(entry('d.cbr'), lookups(), cover);
  assert.deepEqual([unreadCbr.supported, unreadCbr.checking], [false, true]);

  const zipCbr = buildCard(entry('e.cbr'), lookups({ details: () => ({ ...details, location: '/c/e.cbr' }) }), cover);
  assert.equal(zipCbr.supported, true, 'a .cbr that is really a zip reads');

  const gone = buildCard(entry('g.cbz'), lookups({ missing: () => true }), cover);
  assert.deepEqual([gone.missing, gone.supported, gone.checking], [true, false, false]);
});

test('the list is most recently read first, then by title', () => {
  const card = (title: string, lastReadAt: string | null) => ({ ...buildCard(entry(`${title}.cbz`), lookups(), cover), lastReadAt });
  const sorted = [card('b', null), card('A', null), card('old', '2026-01-01T00:00:00Z'), card('new', '2026-12-01T00:00:00Z')].sort(byLastRead);
  assert.deepEqual(
    sorted.map((c) => c.title),
    ['new', 'old', 'A', 'b'],
  );
});

// --- the library, end to end ---

function library(t: TestContext, dir: string) {
  const store = new DeviceStore(':memory:');
  const changes: LocalChange[] = [];
  let lib!: LocalLibrary;
  const folders = new FolderService(store, { onChange: () => lib.foldersChanged(!folders.busy) });
  const details = new FileDetailsReader(store, { makeCover: async (fp) => join(dir, `${fp}.png`) });
  lib = new LocalLibrary(store, folders, details, { onChange: (c) => changes.push(c) });
  return { store, folders, lib, changes };
}

async function idle(lib: LocalLibrary, folders: FolderService): Promise<void> {
  await folders.settled;
  for (let i = 0; i < 200; i++) {
    await new Promise((r) => setTimeout(r, 10));
    if (lib.snapshot().pending === 0 && !lib.snapshot().files.some((f) => f.checking)) return;
  }
  assert.fail('the library never settled');
}

test('a watched folder shows its comics at once and fills in their details behind', async (t) => {
  const dir = scratch(t);
  const comics = join(dir, 'comics');
  mkdirSync(join(comics, 'Series'), { recursive: true });
  writeFileSync(join(comics, 'one.cbz'), comicBytes('one'));
  writeFileSync(join(comics, 'Series', 'two.cbz'), comicBytes('two', 5));
  writeFileSync(join(comics, 'broken.cbz'), 'not a zip');
  writeFileSync(join(comics, 'old.cbr'), Buffer.concat([Buffer.from([0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x00]), Buffer.alloc(30)]));
  const { folders, lib, changes } = library(t, dir);
  await folders.add(comics);
  assert.equal(lib.snapshot().files.length, 4, 'listed straight after the scan');
  assert.ok(lib.snapshot().files.every((f) => f.folder !== null));

  await idle(lib, folders);
  const byName = new Map(lib.snapshot().files.map((f) => [f.fileName, f]));
  assert.equal(byName.get('one.cbz')?.pageCount, 3);
  assert.equal(byName.get('two.cbz')?.pageCount, 5);
  assert.equal(byName.get('two.cbz')?.path, 'Series');
  assert.ok(byName.get('one.cbz')?.cover?.startsWith('dgb-local://covers/'));
  assert.equal(byName.get('broken.cbz')?.unreadable?.short, "Can't be read");
  assert.equal(byName.get('old.cbr')?.unreadable?.short, 'Damaged or incomplete');
  assert.ok(changes.some((c) => c.cards.length > 0), 'cards are reported as they are read');
  assert.ok(changes.some((c) => c.reload), 'and the page is told to ask again when a scan ends');
});

test('a place follows a comic that is renamed and moved, and a vanished file leaves the list at the next scan', async (t) => {
  const dir = scratch(t);
  const comics = join(dir, 'comics');
  mkdirSync(comics);
  writeFileSync(join(comics, 'before.cbz'), comicBytes('x', 4));
  const { store, folders, lib } = library(t, dir);
  await folders.add(comics);
  await idle(lib, folders);
  const first = lib.files()[0];
  assert.ok(first.fingerprint);
  const kept = openPlace(store, { fingerprint: first.fingerprint, name: first.fileName, location: first.location, pageCount: 4 }, at);
  savePage(store, kept.comic, 2, at);
  assert.equal(lib.files()[0].currentPage, 2);

  mkdirSync(join(comics, 'sorted'));
  renameSync(join(comics, 'before.cbz'), join(comics, 'sorted', 'after.cbz'));
  await folders.scan();
  const moved = lib.files();
  assert.equal(moved.length, 1, 'the old name is gone');
  assert.equal(moved[0].fileName, 'after.cbz');
  assert.equal(moved[0].checking, true, 'a new place is read again');
  await idle(lib, folders);
  const settled = lib.files()[0];
  assert.deepEqual([settled.fingerprint, settled.currentPage, settled.readState], [first.fingerprint, 2, 'reading']);
});

test('comics opened on their own are listed once, counted, and can be marked and let go', async (t) => {
  const dir = scratch(t);
  writeFileSync(join(dir, 'solo.cbz'), comicBytes('solo'));
  writeFileSync(join(dir, 'notes.txt'), 'x');
  const { lib, folders } = library(t, dir);
  const first = await lib.listOpened([join(dir, 'solo.cbz'), join(dir, 'notes.txt')]);
  assert.deepEqual([first.added, first.already, first.refused], [1, 0, 1]);
  const second = await lib.listOpened([join(dir, 'solo.cbz')]);
  assert.deepEqual([second.added, second.already], [0, 1]);
  await idle(lib, folders);
  const [solo] = lib.files();
  assert.deepEqual([solo.opened, solo.folder, solo.pageCount], [true, null, 3]);
  assert.equal(lib.knows(solo.location), true);
  assert.equal(lib.knows(join(dir, 'notes.txt')), false, 'only listed files can be acted on');
  assert.equal(lib.mark(solo.location, true)?.readState, 'read');
  assert.equal(lib.mark(join(dir, 'nowhere.cbz'), true), null);
  lib.removeOpened(solo.location);
  assert.equal(lib.files().length, 0);
});

test('a comic opened on its own that is not there says so', async (t) => {
  const dir = scratch(t);
  const { lib, folders, store } = library(t, dir);
  store.addOpened({ location: join(dir, 'gone.cbz'), name: 'gone.cbz', addedAt: 1 });
  lib.startPass();
  await idle(lib, folders);
  const [gone] = lib.files();
  assert.deepEqual([gone.missing, gone.supported, gone.unreadable], [true, false, null]);
});

// --- covers ---

test('a cover is shrunk when it can be, kept as the page when it cannot, and found by fingerprint only', async (t) => {
  const dir = scratch(t);
  const fp = 'ab'.repeat(32);
  const shrunk = new CoverStore(join(dir, 'a'), () => new Uint8Array([0x89, 0x50, 0x4e, 0x47, 1, 2]));
  const path = await shrunk.make(fp, new Uint8Array([0xff, 0xd8, 9]));
  assert.ok(path?.endsWith(`${fp}.png`));
  assert.deepEqual([...(await shrunk.read(fp))!.bytes], [0x89, 0x50, 0x4e, 0x47, 1, 2]);
  assert.equal((await shrunk.read(fp))!.type, 'image/png');

  const raw = new CoverStore(join(dir, 'b'), () => null);
  const webp = new Uint8Array([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50, 7]);
  assert.ok((await raw.make(fp, webp))?.endsWith(`${fp}.orig`));
  const back = await raw.read(fp);
  assert.equal(back?.type, 'image/webp');
  assert.deepEqual([...back!.bytes], [...webp]);

  assert.equal(await raw.read('../../etc/passwd'), null);
  assert.equal(await raw.make('not-a-fingerprint', webp), null);
  assert.equal(await raw.read('cd'.repeat(32)), null, 'no such cover');
  assert.equal(sniffImage(new Uint8Array([0x47, 0x49, 0x46, 0x38])), 'image/gif');
  assert.equal(sniffImage(new Uint8Array([1, 2, 3])), 'application/octet-stream');
});

// Security review, 21 December 2026, findings 1 and 8: a page that can't be shrunk is kept only if it is a small picture, and
// the covers folder doesn't grow for ever.
test("a page that can't be shrunk is kept only if it is a picture, and a small one", async (t) => {
  const dir = scratch(t);
  const raw = new CoverStore(dir, async () => null);
  const jpeg = (size: number) => Object.assign(new Uint8Array(size), { 0: 0xff, 1: 0xd8 });
  assert.equal(await raw.make('a1'.repeat(32), jpeg(MAX_UNSHRUNK_COVER_BYTES + 1)), null, 'too big');
  assert.equal(await raw.make('a2'.repeat(32), new Uint8Array(1000)), null, 'not a picture');
  assert.ok((await raw.make('a3'.repeat(32), jpeg(MAX_UNSHRUNK_COVER_BYTES)))?.endsWith('.orig'));
  const throws = new CoverStore(join(dir, 'x'), () => {
    throw new Error('no');
  });
  assert.equal(await throws.make('a4'.repeat(32), new Uint8Array(10)), null);
});

test('a cover that fails to be written leaves nothing behind', async (t) => {
  const dir = scratch(t);
  const fp = 'b1'.repeat(32);
  mkdirSync(join(dir, `${fp}.png`)); // a folder where the cover should go: the move fails
  const covers = new CoverStore(dir, () => new Uint8Array([0x89, 0x50, 0x4e, 0x47]));
  assert.equal(await covers.make(fp, new Uint8Array([1])), null);
  assert.deepEqual(readdirSync(dir).filter((name) => name.endsWith('.part')), []);
});

test('the sweep deletes covers of comics no longer listed and half-written files, and nothing else', async (t) => {
  const dir = scratch(t);
  const keep = 'c1'.repeat(32);
  const gone = 'c2'.repeat(32);
  for (const name of [`${keep}.png`, `${gone}.png`, `${gone}.orig`, `${keep}.png.123.part`, 'notes.txt']) writeFileSync(join(dir, name), 'x');
  const covers = new CoverStore(dir, () => null);
  assert.equal(await covers.sweep(new Set([keep])), 3);
  assert.deepEqual(readdirSync(dir).sort(), [`${keep}.png`, 'notes.txt']);
  assert.equal(await new CoverStore(join(dir, 'none'), () => null).sweep(new Set()), 0, 'no folder yet');
});

test('the covers address names a fingerprint and nothing else, and is not mistaken for a comic being read', () => {
  const fp = '0f'.repeat(32);
  assert.equal(parseLocalCoverUrl(`dgb-local://covers/${fp}`), fp);
  for (const bad of [
    `dgb-local://covers/${fp}/x`,
    `dgb-local://covers/${fp.slice(1)}`,
    `dgb-local://covers/${fp.toUpperCase()}`,
    `dgb-local://covers/..%2f..%2fsecret`,
    'dgb-local://covers/',
    `dgb-local://covers/${fp}?x=1`,
    `dgb-server://covers/${fp}`,
    `dgb-local://other/${fp}`,
  ]) {
    assert.equal(parseLocalCoverUrl(bad), null, bad);
  }
  assert.equal(parseLocalUrl(`dgb-local://covers/${fp}`), null);
});

test('the protocol answers a cover, refuses other methods, and 404s one it has not got', async (t) => {
  const dir = scratch(t);
  const fp = '1c'.repeat(32);
  const covers = new CoverStore(dir, () => new Uint8Array([0x89, 0x50, 0x4e, 0x47]));
  await covers.make(fp, new Uint8Array([1]));
  const comics = new LocalComics();
  const ok = await localPageResponse({ url: `dgb-local://covers/${fp}`, method: 'GET' }, comics, covers);
  assert.equal(ok.status, 200);
  assert.equal(ok.headers.get('Content-Type'), 'image/png');
  assert.equal(ok.headers.get('X-Content-Type-Options'), 'nosniff');
  assert.equal((await localPageResponse({ url: `dgb-local://covers/${fp}`, method: 'POST' }, comics, covers)).status, 405);
  assert.equal((await localPageResponse({ url: `dgb-local://covers/${'2d'.repeat(32)}`, method: 'GET' }, comics, covers)).status, 404);
  assert.equal((await localPageResponse({ url: `dgb-local://covers/${fp}`, method: 'GET' }, comics)).status, 404, 'no covers kept at all');
});

test('opening a comic gives its fingerprint, the key its place is kept by', async (t) => {
  const dir = scratch(t);
  writeFileSync(join(dir, 'a.cbz'), comicBytes('fp'));
  const opened = await new LocalComics().open(join(dir, 'a.cbz'));
  assert.match(opened.fingerprint, /^[0-9a-f]{64}$/);
});

// --- the command line ---

test('the command line names the first existing comic, from where it was typed', (t) => {
  const dir = scratch(t);
  writeFileSync(join(dir, 'a.cbz'), 'x');
  writeFileSync(join(dir, 'b.CBR'), 'x');
  mkdirSync(join(dir, 'folder.cbz'));
  assert.equal(comicInArgv(['app.exe', join(dir, 'a.cbz')], '/anywhere'), join(dir, 'a.cbz'));
  assert.equal(comicInArgv(['app.exe', 'b.CBR'], dir), join(dir, 'b.CBR'), 'relative to the folder it was typed in');
  assert.equal(comicInArgv(['electron.exe', '.', '--inspect', join(dir, 'a.cbz')], dir), join(dir, 'a.cbz'), 'in development the app folder comes first');
  assert.equal(comicInArgv(['app.exe', join(dir, 'missing.cbz')], dir), null);
  assert.equal(comicInArgv(['app.exe', join(dir, 'folder.cbz')], dir), null, 'a folder is not a comic');
  assert.equal(comicInArgv(['app.exe', join(dir, 'a.txt'), '--flag.cbz'], dir), null);
  assert.equal(comicInArgv(['app.exe'], dir), null);
});

test('a comic in a watched folder that is opened from the list stays the folder\'s: gone from disk, it leaves the list', async (t) => {
  const dir = scratch(t);
  const comics = join(dir, 'comics');
  mkdirSync(comics, { recursive: true });
  writeFileSync(join(comics, 'one.cbz'), comicBytes('one'));
  writeFileSync(join(comics, 'two.cbz'), comicBytes('two'));
  const { store, folders, lib } = library(t, dir);
  await folders.add(comics);
  await idle(lib, folders);
  const one = lib.files().find((f) => f.fileName === 'one.cbz')!;
  const result = await lib.listOpened([one.location]);
  assert.deepEqual([result.added, result.already], [0, 1]);
  assert.equal(store.opened().length, 0, 'it is not also listed as opened on its own');
  rmSync(join(comics, 'one.cbz'));
  await folders.scan();
  assert.deepEqual(lib.files().map((f) => f.fileName), ['two.cbz']);
});
