// Listing watched folders, and the folder service around it (v2.12 Item 6, step 1).
import { test } from 'node:test';
import type { TestContext } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, utimesSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DeviceStore } from '../src/main/library/device-store.ts';
import { listFolder } from '../src/main/library/folder-scan.ts';
import { FolderService } from '../src/main/library/folder-service.ts';
import { canonicalPath, comicEnding, comparable, isInside, isListedName, samePath } from '../src/main/library/location.ts';

function scratch(t: TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), 'db00-reader-scan-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

const touch = (path: string, text = 'x') => writeFileSync(path, text);

test('comic endings are .cbz and .cbr in any case, and nothing else', () => {
  assert.equal(comicEnding('a.cbz'), '.cbz');
  assert.equal(comicEnding('A.CBR'), '.cbr');
  assert.equal(comicEnding('a.zip'), null);
  assert.equal(comicEnding('cbz'), null);
  assert.equal(isListedName('.hidden'), false);
  assert.equal(isListedName('__MACOSX'), false);
  assert.equal(isListedName('Comics'), true);
});

test('paths are compared the way the system does: Windows ignores case, others do not', () => {
  assert.equal(samePath('C:\\Comics\\A.cbz', 'c:\\comics\\a.CBZ', 'win32'), true);
  assert.equal(samePath('/Comics/A.cbz', '/comics/a.cbz', 'linux'), false);
  assert.equal(isInside('/c/comics', '/c/comics/sub/a.cbz', 'linux'), true);
  assert.equal(isInside('/c/comics', '/c/comics-more/a.cbz', 'linux'), false, 'a longer name is not inside');
  assert.equal(isInside('/c/comics', '/c/comics', 'linux'), true);
  assert.equal(comparable('/c/comics/', 'linux'), comparable('/c/comics', 'linux'));
});

test('a folder is listed with its sub-folders, sizes and times; hidden things and other files are left out', async (t) => {
  const dir = scratch(t);
  mkdirSync(join(dir, 'Series One', 'Extras'), { recursive: true });
  mkdirSync(join(dir, '__MACOSX'));
  mkdirSync(join(dir, '.hidden'));
  touch(join(dir, 'top.cbz'), 'abc');
  touch(join(dir, 'LOUD.CBR'));
  touch(join(dir, 'notes.txt'));
  touch(join(dir, '.dotfile.cbz'));
  touch(join(dir, 'Series One', 'one.cbz'));
  touch(join(dir, 'Series One', 'Extras', 'bonus.cbz'));
  touch(join(dir, '__MACOSX', 'junk.cbz'));
  touch(join(dir, '.hidden', 'secret.cbz'));
  utimesSync(join(dir, 'top.cbz'), new Date(2020, 0, 1), new Date(2020, 0, 1));

  const files = await listFolder(dir);
  const byName = new Map(files.map((f) => [f.name, f]));
  assert.deepEqual([...byName.keys()].sort(), ['LOUD.CBR', 'bonus.cbz', 'one.cbz', 'top.cbz']);
  assert.equal(byName.get('top.cbz')?.path, '');
  assert.equal(byName.get('top.cbz')?.size, 3);
  assert.equal(byName.get('top.cbz')?.modified, new Date(2020, 0, 1).getTime());
  assert.equal(byName.get('one.cbz')?.path, 'Series One');
  assert.equal(byName.get('bonus.cbz')?.path, 'Series One/Extras', 'the chain is joined by / on every system');
  assert.equal(byName.get('bonus.cbz')?.location, join(dir, 'Series One', 'Extras', 'bonus.cbz'));
});

test('it says how many have turned up as it goes', async (t) => {
  const dir = scratch(t);
  for (let i = 0; i < 40; i++) touch(join(dir, `c${i}.cbz`));
  const counts: number[] = [];
  await listFolder(dir, (n) => counts.push(n));
  assert.equal(counts.at(-1), 40);
  assert.ok(counts.length > 1, 'in more than one report');
});

test('a folder that is not there is an error for the caller; an empty one is an empty list', async (t) => {
  const dir = scratch(t);
  await assert.rejects(listFolder(join(dir, 'nope')));
  assert.deepEqual(await listFolder(dir), []);
});

test('a link to a folder is not followed', async (t) => {
  const dir = scratch(t);
  mkdirSync(join(dir, 'real'));
  touch(join(dir, 'real', 'a.cbz'));
  try {
    symlinkSync(dir, join(dir, 'real', 'loop'), 'junction');
  } catch {
    t.skip('this system will not make a link here');
    return;
  }
  const files = await listFolder(dir);
  assert.deepEqual(
    files.map((f) => f.name),
    ['a.cbz'],
  );
});

test('the service lists every folder, keeps the last listing of one that goes missing, and lists it again when it returns', async (t) => {
  const root = scratch(t);
  const a = join(root, 'a');
  const b = join(root, 'b');
  mkdirSync(a);
  mkdirSync(b);
  touch(join(a, 'one.cbz'));
  touch(join(b, 'two.cbz'));
  const store = new DeviceStore(':memory:');
  const service = new FolderService(store);
  assert.equal(await service.add(a), 'added');
  assert.equal(await service.add(b), 'added');
  assert.equal(store.allFolderFiles().length, 2);

  // The drive goes away.
  rmSync(b, { recursive: true });
  await service.scan();
  const tree = await canonicalPath(a);
  assert.equal(service.isReachable(tree), true);
  const states = service.states();
  assert.deepEqual(
    states.map((s) => [s.reachable, s.fileCount]),
    [
      [true, 1],
      [false, 1],
    ],
    'the missing folder keeps its last listing',
  );

  mkdirSync(b);
  touch(join(b, 'two.cbz'));
  touch(join(b, 'three.cbz'));
  await service.scan();
  assert.deepEqual(
    service.states().map((s) => [s.reachable, s.fileCount]),
    [
      [true, 1],
      [true, 2],
    ],
  );
});

test('a file that has gone drops off the list at the next scan; the same comic elsewhere is found as a new file', async (t) => {
  const dir = scratch(t);
  touch(join(dir, 'old.cbz'));
  const store = new DeviceStore(':memory:');
  const service = new FolderService(store);
  await service.add(dir);
  rmSync(join(dir, 'old.cbz'));
  mkdirSync(join(dir, 'sorted'));
  touch(join(dir, 'sorted', 'new.cbz'));
  await service.scan();
  assert.deepEqual(
    store.allFolderFiles().map((f) => [f.file.name, f.file.path]),
    [['new.cbz', 'sorted']],
  );
});

test('a folder already covered is not added again, and one that covers others takes their place', async (t) => {
  const root = scratch(t);
  mkdirSync(join(root, 'all', 'sub'), { recursive: true });
  touch(join(root, 'all', 'sub', 'a.cbz'));
  const store = new DeviceStore(':memory:');
  const service = new FolderService(store);
  assert.equal(await service.add(join(root, 'all', 'sub')), 'added');
  assert.equal(await service.add(join(root, 'all', 'sub')), 'alreadyIncluded');
  assert.equal(await service.add(join(root, 'all')), 'added');
  assert.equal(store.folders().length, 1, 'the inner folder was taken over');
  assert.equal(await service.add(join(root, 'all', 'sub')), 'alreadyIncluded', 'now covered by the outer');
  assert.equal(store.allFolderFiles().length, 1);
});

test('two scans at once share one listing, and a focus scan soon after another is skipped', async (t) => {
  const dir = scratch(t);
  touch(join(dir, 'a.cbz'));
  let listed = 0;
  let clock = 1000;
  const store = new DeviceStore(':memory:');
  const service = new FolderService(store, {
    now: () => clock,
    list: async (tree) => {
      listed++;
      return listFolder(tree);
    },
  });
  await service.add(dir);
  listed = 0;
  await Promise.all([service.scan(), service.scan()]);
  assert.equal(listed, 1);
  clock += 5_000;
  await service.scanIfStale(15_000);
  assert.equal(listed, 1, 'too soon');
  clock += 20_000;
  await service.scanIfStale(15_000);
  assert.equal(listed, 2);
});

test('removing a folder keeps nothing of it in the list', async (t) => {
  const dir = scratch(t);
  touch(join(dir, 'a.cbz'));
  const store = new DeviceStore(':memory:');
  const service = new FolderService(store);
  await service.add(dir);
  service.remove(await canonicalPath(dir));
  assert.equal(store.folders().length, 0);
  assert.equal(store.allFolderFiles().length, 0);
});
