// Reading a zip from storage a piece at a time, across the kinds of zip file a comic
// can be; what kind of archive a file is; and the rules for names. Ported from the
// mobile app's local_cbz_service_test.dart, archive_listing_test.dart and its zip tests.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { TestContext } from 'node:test';
import {
  archiveKindOf,
  ArchiveUnreadable,
  sniffArchive,
  UNREADABLE_MESSAGES,
  UNREADABLE_REASONS,
} from '../src/main/archive/archive-kind.ts';
import { fingerprintOf, isJunkEntry, isPageName, pageOrder, readPages } from '../src/main/archive/fingerprint.ts';
import { BytesZipSource, FileZipSource, readZipEntries, readZipEntry } from '../src/main/archive/zip-reader.ts';
import type { ZipBytes, ZipSource } from '../src/main/archive/zip-reader.ts';
import { buildZip } from './support/zip-builder.ts';

const ONE = new TextEncoder().encode('one '.repeat(40));
const TWO = new TextEncoder().encode('two '.repeat(40));
const text = (bytes: Uint8Array): string => new TextDecoder().decode(bytes);

// Written by Python's zipfile (or the mobile app's tests), for layouts the builder doesn't make.
// Each holds a/001.jpg ("one " x 40), b/002.png ("two " x 40) and notes.txt.
const DATA_DESCRIPTORS =
  'UEsDBBQACAAAAAAAIQAAAAAAAAAAAAAAAAACAAAAYS9QSwcIAAAAAAAAAAAAAAAAUEsDBB' +
  'QACAAIAAAAIQAAAAAAAAAAAAAAAAAJAAAAYi8wMDIucG5nKynPVygZxBgAUEsHCJPbI8sJ' +
  'AAAAoAAAAFBLAwQUAAgACAAAACEAAAAAAAAAAAAAAAAACQAAAGEvMDAxLmpwZ8vPS1XIH8' +
  'QYAFBLBwhVu+/uCQAAAKAAAABQSwMEFAAIAAgAAAAhAAAAAAAAAAAAAAAAAAkAAABub3Rl' +
  'cy50eHTLyy9RSFQoSExPBQBQSwcI8S7+fwwAAAAKAAAAUEsBAhQAFAAIAAAAAAAhAAAAAA' +
  'AAAAAAAAAAAAIAAAAAAAAAAAAAAIABAAAAAGEvUEsBAhQAFAAIAAgAAAAhAJPbI8sJAAAA' +
  'oAAAAAkAAAAAAAAAAAAAAIABMAAAAGIvMDAyLnBuZ1BLAQIUABQACAAIAAAAIQBVu+/uCQ' +
  'AAAKAAAAAJAAAAAAAAAAAAAACAAXAAAABhLzAwMS5qcGdQSwECFAAUAAgACAAAACEA8S7+' +
  'fwwAAAAKAAAACQAAAAAAAAAAAAAAgAGwAAAAbm90ZXMudHh0UEsFBgAAAAAEAAQA1QAAAP' +
  'MAAAAAAA==';
const ZIP64 =
  'UEsDBBQAAAAAAAAAIQAAAAAAAAAAAAAAAAACAAAAYS9QSwMELQAAAAgAAAAhAJPbI8v///' +
  '///////wkAFABiLzAwMi5wbmcBABAAoAAAAAAAAAAJAAAAAAAAACspz1coGcQYAFBLAwQt' +
  'AAAACAAAACEAVbvv7v//////////CQAUAGEvMDAxLmpwZwEAEACgAAAAAAAAAAkAAAAAAA' +
  'AAy89LVcgfxBgAUEsDBC0AAAAIAAAAIQDxLv5///////////8JABQAbm90ZXMudHh0AQAQ' +
  'AAoAAAAAAAAADAAAAAAAAADLyy9RSFQoSExPBQBQSwECFAAUAAAAAAAAACEAAAAAAAAAAA' +
  'AAAAAAAgAAAAAAAAAAAAAAgAEAAAAAYS9QSwECLQAtAAAACAAAACEAk9sjy///////////' +
  'CQAcAAAAAAAAAAAAgAH/////Yi8wMDIucG5nAQAYAKAAAAAAAAAACQAAAAAAAAAgAAAAAA' +
  'AAAFBLAQItAC0AAAAIAAAAIQBVu+/u//////////8JABwAAAAAAAAAAACAAf////9hLzAw' +
  'MS5qcGcBABgAoAAAAAAAAAAJAAAAAAAAAGQAAAAAAAAAUEsBAi0ALQAAAAgAAAAhAPEu/n' +
  '///////////wkAHAAAAAAAAAAAAIAB/////25vdGVzLnR4dAEAGAAKAAAAAAAAAAwAAAAA' +
  'AAAAqAAAAAAAAABQSwYGLAAAAAAAAAAtAC0AAAAAAAAAAAAEAAAAAAAAAAQAAAAAAAAAKQ' +
  'EAAAAAAADvAAAAAAAAAFBLBgcAAAAAGAIAAAAAAAABAAAAUEsFBgAAAAAEAAQAKQEAAO8A' +
  'AAAAAA==';
const BZIP2 =
  'UEsDBBQAAAAAAAAAIQAAAAAAAAAAAAAAAAACAAAAYS9QSwMELgAAAAwAAAAhAJPbI8swAA' +
  'AAoAAAAAkAAABiLzAwMi5wbmdCWmg5MUFZJlNZH963PgAAO5GAQAAAAISAIAAwzTQKUGCc' +
  'JonCeLuSKcKEgP71ufBQSwMELgAAAAwAAAAhAFW77+4uAAAAoAAAAAkAAABhLzAwMS5qcG' +
  'dCWmg5MUFZJlNZpKWmagAAT5EAQAACAaAAMM00ClBgmicJwni7kinChIUlLTNQUEsDBC4A' +
  'AAAMAAAAIQDxLv5/MAAAAAoAAAAJAAAAbm90ZXMudHh0QlpoOTFBWSZTWb4GuFcAAAMRgE' +
  'AAIoHEACAAMQwIINNqaRKGnE8XckU4UJC+BrhXUEsBAhQAFAAAAAAAAAAhAAAAAAAAAAAA' +
  'AAAAAAIAAAAAAAAAAAAAAIABAAAAAGEvUEsBAi4ALgAAAAwAAAAhAJPbI8swAAAAoAAAAA' +
  'kAAAAAAAAAAAAAAIABIAAAAGIvMDAyLnBuZ1BLAQIuAC4AAAAMAAAAIQBVu+/uLgAAAKAA' +
  'AAAJAAAAAAAAAAAAAACAAXcAAABhLzAwMS5qcGdQSwECLgAuAAAADAAAACEA8S7+fzAAAA' +
  'AKAAAACQAAAAAAAAAAAAAAgAHMAAAAbm90ZXMudHh0UEsFBgAAAAAEAAQA1QAAACMBAAAA' +
  'AA==';

const b64 = (s: string): Uint8Array => new Uint8Array(Buffer.from(s, 'base64'));

/** The zip64 fixture with the old end record deferring to the zip64 one, as in files too big for the old fields. */
function zip64Only(): Uint8Array {
  const out = b64(ZIP64);
  const end = new DataView(out.buffer, out.byteLength - 22);
  end.setUint16(8, 0xffff, true);
  end.setUint16(10, 0xffff, true);
  end.setUint32(12, 0xffffffff, true);
  end.setUint32(16, 0xffffffff, true);
  return out;
}

const built = (method: 0 | 8, comment = ''): Uint8Array =>
  buildZip(
    [
      { name: 'b/002.png', data: TWO, method },
      { name: 'a/001.jpg', data: ONE, method },
      { name: 'notes.txt', data: 'not a page', method },
    ],
    comment,
  );

const layouts: Record<string, Uint8Array> = {
  'compressed pages': built(8),
  'stored pages': built(0),
  'with an archive comment': built(8, `{"ComicBookInfo/1.0": "${'x'.repeat(3000)}"}`),
  'with data descriptors': b64(DATA_DESCRIPTORS),
  zip64: b64(ZIP64),
  'zip64 end record only': zip64Only(),
  'bzip2 compressed pages': b64(BZIP2),
};

for (const [layout, bytes] of Object.entries(layouts)) {
  test(`reads the pages in name order: ${layout}`, async () => {
    const source = new BytesZipSource(bytes);
    const pages = await readPages(source);
    const names = pageOrder(pages);
    assert.deepEqual(names, ['a/001.jpg', 'b/002.png']);
    assert.deepEqual(await readZipEntry(source, pages.get(names[0])!), ONE);
    assert.deepEqual(await readZipEntry(source, pages.get(names[1])!), TWO);
  });
}

function tempFile(t: TestContext, bytes: Uint8Array, name = 'comic.cbz'): string {
  const dir = mkdtempSync(join(tmpdir(), 'db00-reader-zip-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const path = join(dir, name);
  writeFileSync(path, bytes);
  return path;
}

test('the same layouts read from a file on disk', async (t) => {
  for (const [layout, bytes] of Object.entries(layouts)) {
    const source = new FileZipSource(tempFile(t, bytes));
    const pages = await readPages(source);
    assert.equal(pages.size, 2, layout);
    assert.deepEqual(await readZipEntry(source, pages.get('b/002.png')!), TWO, layout);
  }
});

// Had the page been read on opening, it would come back as it was; read when asked, its changed bytes fail the list's checksum.
test('a page is read from the file when it is asked for, not on opening', async (t) => {
  const path = tempFile(t, built(0));
  const source = new FileZipSource(path);
  const pages = await readPages(source);

  // Change page 1 where it lies. Stored pages appear in the file as they are.
  const bytes = readFileSync(path);
  const at = bytes.indexOf('one one');
  bytes.set(new TextEncoder().encode('ONE'), at);
  writeFileSync(path, bytes);

  await assert.rejects(readZipEntry(source, pages.get('a/001.jpg')!), { name: 'FormatError' });
  assert.match(text(await readZipEntry(source, pages.get('b/002.png')!)), /^two two/);
});

/** A source that notes every read, over a zip held in memory. */
function recording(bytes: Uint8Array): { source: ZipSource; reads: Array<[number, number]> } {
  const reads: Array<[number, number]> = [];
  const source: ZipSource = {
    withBytes: (body) =>
      body({
        length: bytes.length,
        read: async (start, count) => {
          reads.push([start, count]);
          return bytes.subarray(start, start + count);
        },
      } satisfies ZipBytes),
  };
  return { source, reads };
}

test('listing a big zip reads only its end, and a page reads only that page', async () => {
  const big = new Uint8Array(3_000_000).map((_, i) => (i * 7) & 0xff);
  const bytes = buildZip([
    { name: '001.jpg', data: big },
    { name: '002.jpg', data: big },
    { name: '003.jpg', data: big },
  ]);
  const { source, reads } = recording(bytes);

  const entries = await readZipEntries(source);
  const listed = reads.reduce((n, [, count]) => n + count, 0);
  assert.ok(listed < 100_000, `listing read ${listed} bytes of ${bytes.length}`);

  reads.length = 0;
  const page = await readZipEntry(source, entries[1]);
  assert.equal(page.length, big.length);
  const pageRead = reads.reduce((n, [, count]) => n + count, 0);
  assert.ok(pageRead < big.length + 100, `reading a page read ${pageRead} bytes`);
});

test('a file that gives back less than asked is refused, not read past its end', async () => {
  const bytes = built(0);
  const stingy: ZipSource = {
    withBytes: (body) => body({ length: bytes.length, read: async (start) => bytes.subarray(start, start + 5) }),
  };
  await assert.rejects(readZipEntries(stingy), { name: 'FormatError' });
});

for (const [what, bytes] of [
  ['a RAR file', new TextEncoder().encode('Rar! not a zip archive'.repeat(10000))],
  ['an empty file', new Uint8Array(0)],
  ['a zip cut short', built(0).subarray(0, 200)],
  ['a file of nothing but the zip signature', Uint8Array.from([0x50, 0x4b, 3, 4])],
] as const) {
  test(`${what} is refused`, { timeout: 10_000 }, async () => {
    await assert.rejects(readZipEntries(new BytesZipSource(bytes)), { name: 'FormatError' });
    await assert.rejects(readPages(new BytesZipSource(bytes)), { name: 'ArchiveUnreadable' });
  });
}

test('a zip cut short is damaged, and anything else that is not a zip is not supported', async () => {
  await assert.rejects(readPages(new BytesZipSource(built(0).subarray(0, 200))), { reason: 'damaged' });
  await assert.rejects(readPages(new BytesZipSource(new Uint8Array(0))), { reason: 'notSupported' });
  await assert.rejects(readPages(new BytesZipSource(new TextEncoder().encode('just text, not a zip'))), {
    reason: 'notSupported',
  });
});

test('a damaged file list is refused', async () => {
  const bytes = built(0).slice();
  const at = bytes.length - 22; // the end record, which points at the file list
  new DataView(bytes.buffer).setUint16(at + 10, 40, true); // claims forty entries
  await assert.rejects(readZipEntries(new BytesZipSource(bytes)), { name: 'FormatError' });
});

test('a password-protected entry, an unknown method and damaged data are refused when read', async () => {
  const bytes = buildZip([
    { name: 'locked.jpg', data: ONE, flags: 0x1 },
    { name: 'odd.jpg', data: ONE, method: 99 },
    { name: 'bad.jpg', data: ONE, method: 8 },
  ]);
  const source = new BytesZipSource(bytes);
  const [locked, odd, bad] = await readZipEntries(source);
  await assert.rejects(readZipEntry(source, locked), /Password-protected/);
  await assert.rejects(readZipEntry(source, odd), /Unsupported compression method 99/);

  // Spoil the deflated bytes of the third entry.
  const damaged = bytes.slice();
  damaged.fill(0xff, bad.offset + 30 + 'bad.jpg'.length, bad.offset + 30 + 'bad.jpg'.length + 4);
  const entries = await readZipEntries(new BytesZipSource(damaged));
  await assert.rejects(readZipEntry(new BytesZipSource(damaged), entries[2]), { name: 'FormatError' });
});

// The list can say anything (security review, 21 December 2026, findings 1 and 6). Unpacking stops at the size it gives, and
// bytes that don't come to its size and checksum are refused, so a few bytes can't unpack to gigabytes and a zip can't borrow
// another comic's fingerprint.

test('an entry that unpacks to more than its list says is refused, without unpacking the rest', async () => {
  const big = new Uint8Array(20_000_000);
  const bombs = buildZip([
    { name: 'deflate.jpg', data: big, method: 8, size: 1024 },
    { name: 'stored.jpg', data: big, size: 1024 },
    // 49 bytes of bzip2 that unpack to 10 MB.
    { name: 'bzip2.jpg', data: readFileSync(new URL('fixtures/bzip2/zeros-10mb.bz2', import.meta.url)), method: 12, size: 1024, crc32: 0 },
  ]);
  const source = new BytesZipSource(bombs);
  for (const entry of await readZipEntries(source)) {
    const started = performance.now();
    await assert.rejects(readZipEntry(source, entry), { name: 'FormatError' }, entry.name);
    assert.ok(performance.now() - started < 1000, `${entry.name} took too long to refuse`);
  }
});

test('an entry that unpacks to less than its list says is refused', async () => {
  const source = new BytesZipSource(buildZip([{ name: 'short.jpg', data: ONE, method: 8, size: ONE.length + 1 }]));
  const [entry] = await readZipEntries(source);
  await assert.rejects(readZipEntry(source, entry), { name: 'FormatError' });
});

test("an entry whose bytes don't match the list's checksum is refused, deflated or stored", async () => {
  for (const method of [0, 8]) {
    const source = new BytesZipSource(buildZip([{ name: 'other.jpg', data: ONE, method, crc32: 0x12345678 }]));
    const [entry] = await readZipEntries(source);
    await assert.rejects(readZipEntry(source, entry), { name: 'FormatError' }, `method ${method}`);
  }
});

test('an entry whose packed size is far more than it could unpack from is refused before it is read', async () => {
  const source = new BytesZipSource(buildZip([{ name: 'padded.jpg', data: new Uint8Array(100_000), size: 10 }]));
  const [entry] = await readZipEntries(source);
  await assert.rejects(readZipEntry(source, entry), { name: 'FormatError' });
});

test('an empty entry reads as empty', async () => {
  for (const method of [0, 8]) {
    const source = new BytesZipSource(buildZip([{ name: 'empty.jpg', data: '', method }]));
    const [entry] = await readZipEntries(source);
    assert.equal((await readZipEntry(source, entry)).length, 0);
  }
});

// What the fingerprint depends on: how a name is read, and which names are pages.

test('names are read as UTF-8 whatever the flag says, with slashes forward and bad bytes replaced', async () => {
  const bytes = buildZip([
    { name: 'café/p1.jpg', data: 'x', flags: 0 }, // UTF-8, flag not set
    { name: 'a\\b\\p2.png', data: 'x', flags: 0x800 },
    { name: Uint8Array.from([0x70, 0xff, 0x2e, 0x6a, 0x70, 0x67]), data: 'x' }, // p, a bad byte, .jpg
    { name: Uint8Array.from([0xef, 0xbb, 0xbf, 0x70, 0x33, 0x2e, 0x67, 0x69, 0x66]), data: 'x' }, // BOM, then p3.gif
  ]);
  const names = (await readZipEntries(new BytesZipSource(bytes))).map((e) => e.name);
  assert.deepEqual(names, ['café/p1.jpg', 'a/b/p2.png', 'p�.jpg', 'p3.gif']);
});

test('a repeated name keeps the last entry', async () => {
  const bytes = buildZip([
    { name: 'p1.jpg', data: 'first' },
    { name: 'p1.jpg', data: 'the last, longer' },
  ]);
  const pages = await readPages(new BytesZipSource(bytes));
  assert.equal(pages.size, 1);
  assert.equal(pages.get('p1.jpg')!.size, 'the last, longer'.length);
});

test('Mac junk files, hidden files and folders are not pages', () => {
  for (const name of ['__MACOSX/p1.jpg', 'a/__MACOSX/x.jpg', 'a/._p1.jpg', '.hidden.png']) {
    assert.equal(isJunkEntry(name), true, name);
    assert.equal(isPageName(name), false, name);
  }
  assert.equal(isPageName('p1.jpg'), true);
  assert.equal(isPageName('__MACOSX_not/p1.jpg'), true);
  assert.equal(isPageName('a/b/'), false);
  assert.equal(isPageName('dir.jpg/'), false);
});

test('only these picture types are pages, in any case', () => {
  for (const name of ['a.jpg', 'a.JPEG', 'a.Png', 'a.gif', 'a.webp', 'a.bmp', 'dir.v2/a.jpg']) {
    assert.equal(isPageName(name), true, name);
  }
  for (const name of ['a.txt', 'a.xml', 'a.tif', 'a.jpg.bak', 'a', 'a.', 'dir.jpg/a', 'ComicInfo.xml']) {
    assert.equal(isPageName(name), false, name);
  }
});

test('names are ordered by UTF-16 code unit, so a character outside the basic plane sorts before U+FF5E', () => {
  const pages = new Map([
    ['～.jpg', 0],
    ['\u{1f600}.jpg', 0], // a pair of surrogates, which start at U+D800
    ['b.jpg', 0],
    ['B.jpg', 0],
    ['a/1.jpg', 0],
    ['a.jpg', 0],
  ]);
  assert.deepEqual(pageOrder(pages), ['B.jpg', 'a.jpg', 'a/1.jpg', 'b.jpg', '\u{1f600}.jpg', '～.jpg']);
});

test('the fingerprint is the SHA-256 of each page\'s CRC-32 and size, little-endian, in name order', () => {
  // One page, CRC 0x01020304, size 5: the bytes 04 03 02 01 05 00 00 00 00 00 00 00. The hash is
  // Python's hashlib over those twelve bytes, so it does not come from this code.
  const one = new Map([['p1.jpg', { name: 'p1.jpg', crc32: 0x01020304, size: 5 }]]);
  assert.equal(fingerprintOf(one), '65c754b42058ea710ec4f0f7439286d8767f0e26c749c0d792a8e92105eeaf18');

  // Pages go in name order, whatever order they were found in, and a size past 32 bits fits.
  const forward = new Map([
    ['a.jpg', { name: 'a.jpg', crc32: 0xffffffff, size: 2 ** 33 }],
    ['b.jpg', { name: 'b.jpg', crc32: 1, size: 1 }],
  ]);
  const backward = new Map([...forward].reverse());
  assert.equal(fingerprintOf(backward), fingerprintOf(forward));
  assert.equal(fingerprintOf(forward), createHash('sha256')
    .update(Uint8Array.from([255, 255, 255, 255, 0, 0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0]))
    .digest('hex'));
});

test('a comic with no pages gets the hash of nothing', () => {
  assert.equal(fingerprintOf(new Map()), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
});

// What kind of archive a file is.

const RAR4 = [0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x00];
const RAR5 = [0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x01, 0x00];
const kindOf = (bytes: ArrayLike<number>): ReturnType<typeof sniffArchive> =>
  sniffArchive(new BytesZipSource(Uint8Array.from(bytes)));

test('a zip is a zip, whatever it is called, and so is an empty or a spanned one', async () => {
  assert.equal(await kindOf(built(0)), 'zip');
  assert.equal(await kindOf([0x50, 0x4b, 0x05, 0x06, ...new Array(18).fill(0)]), 'zip');
  assert.equal(await kindOf([0x50, 0x4b, 0x07, 0x08, 0, 0, 0, 0]), 'zip');
  assert.equal(await kindOf([0x50, 0x4b, 0x01, 0x02, 0, 0, 0, 0]), 'unknown');
});

test('RAR4 and RAR5 are told apart by their signatures, even a file that is only a signature', async () => {
  assert.equal(await kindOf([...RAR4, 0, 0]), 'rar4');
  assert.equal(await kindOf([...RAR5, 0, 0]), 'rar5');
  assert.equal(await kindOf(RAR4), 'rar4');
  assert.equal(await kindOf(RAR5), 'rar5');
});

test('RAR 1.x, an unknown version, junk, a file too short to tell and an empty one are unknown', async () => {
  assert.equal(await kindOf([0x52, 0x45, 0x7e, 0x5e, 0, 0, 0, 0]), 'unknown');
  assert.equal(await kindOf([0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x02, 0x00]), 'unknown');
  assert.equal(await kindOf(new TextEncoder().encode('not an archive at all')), 'unknown');
  assert.equal(await kindOf([0x50, 0x4b]), 'unknown');
  assert.equal(await kindOf([]), 'unknown');
});

test('the kind is told from a file that is open already, as a reader that has it open does', async () => {
  const bytes = Uint8Array.from([...RAR5, 1, 2, 3]);
  const file: ZipBytes = { length: bytes.length, read: async (start, count) => bytes.subarray(start, start + count) };
  assert.equal(await archiveKindOf(file), 'rar5');
});

test('an unreadable archive is a format error that carries its reason and a message', () => {
  for (const reason of UNREADABLE_REASONS) {
    const error = new ArchiveUnreadable(reason);
    assert.equal(error.name, 'ArchiveUnreadable');
    assert.equal(error.reason, reason);
    assert.ok(error.message.length > 0);
    assert.equal(error.message, UNREADABLE_MESSAGES[reason]);
  }
  assert.deepEqual([...UNREADABLE_REASONS], [
    'notSupported',
    'damaged',
    'passwordProtected',
    'multiPart',
    'solidRar4',
    'noChecksums',
  ]);
});
