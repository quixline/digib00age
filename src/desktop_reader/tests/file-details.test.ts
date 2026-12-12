// Reading a comic's details once and keeping them (v2.12 Item 6, step 1).
import { test } from 'node:test';
import type { TestContext } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtempSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DeviceStore } from '../src/main/library/device-store.ts';
import { FileDetailsReader, inspectComic } from '../src/main/library/file-details.ts';
import { fullWording, wordingFor } from '../src/main/library/unreadable.ts';
import { fingerprintOfFile } from '../src/main/archive/fingerprint.ts';
import { rar5Archive, rar5End, rar5File, rar5Main } from './support/rar-builder.ts';
import { buildZip } from './support/zip-builder.ts';

function scratch(t: TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), 'db00-reader-details-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

const comic = (pages = ['002.jpg', '001.jpg', 'notes.txt', '.hidden.jpg']) => buildZip(pages.map((name, i) => ({ name, data: `page ${name} ${i}`, method: 8 })));

function reader(store: DeviceStore, covers: { made: string[] }, cover: string | null = '/covers/x.png') {
  return new FileDetailsReader(store, {
    makeCover: async (fingerprint) => {
      covers.made.push(fingerprint);
      return cover;
    },
  });
}

test('a comic gives its page count, fingerprint and first page, in reading order', async (t) => {
  const file = join(scratch(t), 'a.cbz');
  writeFileSync(file, comic());
  const facts = await inspectComic(file);
  assert.equal(facts.pageCount, 2, 'only the pictures that are not hidden');
  assert.equal(facts.fingerprint, await fingerprintOfFile(file));
  assert.equal(new TextDecoder().decode(facts.cover!), 'page 001.jpg 1', 'the first by name, not by position');
});

test('a RAR is read as a RAR whatever it is called, and a broken one is damaged, not "not a comic"', async (t) => {
  const dir = scratch(t);
  writeFileSync(join(dir, 'a.cbr'), Buffer.concat([Buffer.from([0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x00]), Buffer.alloc(40)]));
  writeFileSync(join(dir, 'b.cbz'), Buffer.concat([Buffer.from([0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x01, 0x00]), Buffer.alloc(40)]));
  await assert.rejects(inspectComic(join(dir, 'a.cbr')), { name: 'ArchiveUnreadable', reason: 'damaged' });
  await assert.rejects(inspectComic(join(dir, 'b.cbz')), { name: 'ArchiveUnreadable', reason: 'damaged' });
});

test('a RAR gives its page count and fingerprint, the same as the zip of those pages, and no cover yet', async (t) => {
  const dir = scratch(t);
  const crcs = [0x11111111, 0x22222222, 0x33333333];
  writeFileSync(
    join(dir, 'a.cbr'),
    rar5Archive([rar5Main(), ...crcs.map((crc, i) => rar5File(`00${i + 1}.jpg`, { size: 10 + i, crc })), rar5File('notes.txt', { size: 4, crc: 9 }), rar5End()]),
  );
  const facts = await inspectComic(join(dir, 'a.cbr'));
  assert.equal(facts.pageCount, 3);
  assert.equal(facts.cover, null);
  // The same as the fingerprint of three pages with those checksums and sizes, in name order.
  const data = new DataView(new ArrayBuffer(36));
  crcs.forEach((crc, i) => {
    data.setUint32(i * 12, crc, true);
    data.setBigUint64(i * 12 + 4, BigInt(10 + i), true);
  });
  assert.equal(facts.fingerprint, createHash('sha256').update(new Uint8Array(data.buffer)).digest('hex'));
});

test('a zip called .cbr is read as the zip it is', async (t) => {
  const file = join(scratch(t), 'really-a-zip.cbr');
  writeFileSync(file, comic());
  assert.equal((await inspectComic(file)).pageCount, 2);
});

test('the details are read once, saved, and reused while the file is as it was', async (t) => {
  const file = join(scratch(t), 'a.cbz');
  writeFileSync(file, comic());
  const store = new DeviceStore(':memory:');
  const covers = { made: [] as string[] };
  const kept = join(scratch(t), 'cover.png');
  writeFileSync(kept, 'png');
  const details = reader(store, covers, kept);
  const first = await details.read(file, 100, 50);
  assert.equal(first?.pageCount, 2);
  assert.equal(first?.fingerprint, await fingerprintOfFile(file));
  assert.equal(covers.made.length, 1);
  assert.deepEqual(store.details(file), first);

  // Nothing is read again: even a file that has since been replaced answers from what was saved.
  writeFileSync(file, 'now it is not a comic');
  const again = await details.read(file, 100, 50);
  assert.equal(again?.fingerprint, first?.fingerprint, 'same stamp and size: nothing is read again');
});

test('a changed stamp or size reads the file afresh', async (t) => {
  const file = join(scratch(t), 'a.cbz');
  writeFileSync(file, comic(['1.jpg']));
  const store = new DeviceStore(':memory:');
  const covers = { made: [] as string[] };
  const details = reader(store, covers, null);
  const one = await details.read(file, 1, 10);
  assert.equal(one?.pageCount, 1);
  assert.equal(one?.coverPath, null);
  writeFileSync(file, comic(['1.jpg', '2.jpg', '3.jpg']));
  assert.equal((await details.read(file, 2, 10))?.pageCount, 3, 'a new stamp');
  writeFileSync(file, comic(['1.jpg', '2.jpg']));
  assert.equal((await details.read(file, 2, 99))?.pageCount, 2, 'a new size');
});

test('a cover that has gone from disk is made again', async (t) => {
  const dir = scratch(t);
  const file = join(dir, 'a.cbz');
  const cover = join(dir, 'cover.png');
  writeFileSync(file, comic());
  writeFileSync(cover, 'png');
  const store = new DeviceStore(':memory:');
  const covers = { made: [] as string[] };
  const details = reader(store, covers, cover);
  await details.read(file, 1, 1);
  await details.read(file, 1, 1);
  assert.equal(covers.made.length, 1, 'still there: not made again');
  rmSync(cover);
  await details.read(file, 1, 1);
  assert.equal(covers.made.length, 2);
});

test('a file read twice at once is read once', async (t) => {
  const file = join(scratch(t), 'a.cbz');
  writeFileSync(file, comic());
  const store = new DeviceStore(':memory:');
  const covers = { made: [] as string[] };
  const details = reader(store, covers);
  const [x, y] = await Promise.all([details.read(file, 1, 1), details.read(file, 1, 1)]);
  assert.equal(x, y);
  assert.equal(covers.made.length, 1);
});

test('files that cannot be read say why, and say it only while it is true', async (t) => {
  const dir = scratch(t);
  const store = new DeviceStore(':memory:');
  const details = reader(store, { made: [] });
  writeFileSync(join(dir, 'text.cbz'), 'just words, not a comic');
  writeFileSync(join(dir, 'cut.cbz'), comic().subarray(0, 60));
  writeFileSync(join(dir, 'rar.cbr'), Buffer.concat([Buffer.from([0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x00]), Buffer.alloc(40)]));
  writeFileSync(join(dir, 'empty.cbz'), buildZip([{ name: 'readme.txt', data: 'no pages' }]));

  assert.equal(await details.read(join(dir, 'text.cbz'), 1, 1), null);
  assert.equal(details.unreadable(join(dir, 'text.cbz')), 'notSupported');
  assert.equal(await details.read(join(dir, 'cut.cbz'), 1, 1), null);
  assert.equal(details.unreadable(join(dir, 'cut.cbz')), 'damaged');
  assert.equal(await details.read(join(dir, 'rar.cbr'), 1, 1), null);
  assert.equal(details.unreadable(join(dir, 'rar.cbr')), 'damaged');
  assert.equal(await details.read(join(dir, 'empty.cbz'), 1, 1), null);
  assert.equal(details.unreadable(join(dir, 'empty.cbz')), 'notSupported');
  assert.equal(store.allDetails().size, 0, 'nothing is kept about a file that cannot be read');

  // Mended: the verdict goes.
  writeFileSync(join(dir, 'text.cbz'), comic());
  assert.notEqual(await details.read(join(dir, 'text.cbz'), 2, 2), null);
  assert.equal(details.unreadable(join(dir, 'text.cbz')), undefined);
});

test('a comic whose pages are locked is still listed and told apart, with no cover (opening it says why)', async (t) => {
  const file = join(scratch(t), 'locked.cbz');
  writeFileSync(file, buildZip([{ name: '1.jpg', data: 'x', flags: 1 }]));
  const covers = { made: [] as string[] };
  const got = await reader(new DeviceStore(':memory:'), covers).read(file, 1, 1);
  assert.equal(got?.pageCount, 1);
  assert.equal(covers.made.length, 0);
});

test('a file that has gone is missing, not unreadable', async (t) => {
  const dir = scratch(t);
  const details = reader(new DeviceStore(':memory:'), { made: [] });
  assert.equal(await details.read(join(dir, 'gone.cbz'), 1, 1), null);
  assert.equal(details.isMissing(join(dir, 'gone.cbz')), true);
  assert.equal(details.unreadable(join(dir, 'gone.cbz')), undefined);
});

test('a renamed or moved comic has the same fingerprint, so its place follows it', async (t) => {
  const dir = scratch(t);
  writeFileSync(join(dir, 'old name.cbz'), comic());
  const store = new DeviceStore(':memory:');
  const details = reader(store, { made: [] });
  const before = await details.read(join(dir, 'old name.cbz'), 1, 1);
  renameSync(join(dir, 'old name.cbz'), join(dir, 'new name.cbz'));
  const after = await details.read(join(dir, 'new name.cbz'), 1, 1);
  assert.equal(after?.fingerprint, before?.fingerprint);
});

test('every reason has its words, and conversion is only suggested where it helps', () => {
  assert.equal(wordingFor('damaged').short, 'Damaged or incomplete');
  assert.equal(wordingFor('solidRar4').hint, 'Convert it to CBZ on your server with Convert Archives.');
  assert.equal(wordingFor('notSupported').hint, undefined);
  assert.match(fullWording('noChecksums'), /CRC-32\) the app needs to tell comics apart\. Convert it to CBZ/);
});

test('a file that has gone is noticed, and noticed again when it is put back', async (t) => {
  const dir = scratch(t);
  const file = join(dir, 'a.cbz');
  writeFileSync(file, comic());
  const store = new DeviceStore(':memory:');
  t.after(() => store.close());
  const r = reader(store, { made: [] });
  assert.equal(await r.checkExists(file), false, 'there, and was never said to be missing: nothing changed');
  renameSync(file, file + '.away');
  assert.equal(await r.checkExists(file), true, 'it has just gone');
  assert.equal(r.isMissing(file), true);
  assert.equal(await r.checkExists(file), false, 'still gone: nothing new to report');
  renameSync(file + '.away', file);
  assert.equal(await r.checkExists(file), true, 'back');
  assert.equal(r.isMissing(file), false);
});
