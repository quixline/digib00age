// Reading the list of files in a RAR without unpacking it. Ported from the mobile app's rar_reader_test.dart
// (v2.12 Item 9); the cases are the same, built by hand in tests/support/rar-builder.ts.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { readRarListing, ordinalsOf } from '../src/main/archive/rar-reader.ts';
import { BytesZipSource, FileZipSource } from '../src/main/archive/zip-reader.ts';
import type { ZipBytes, ZipSource } from '../src/main/archive/zip-reader.ts';
import type { UnreadableReason } from '../src/main/archive/archive-kind.ts';
import { buildZip } from './support/zip-builder.ts';
import {
  le32,
  rar4Archive,
  rar4Block,
  rar4End,
  rar4File,
  rar4Main,
  rar4Signature,
  rar5Archive,
  rar5Block,
  rar5EncryptionHeader,
  rar5End,
  rar5File,
  rar5Main,
  rar5Signature,
  vint,
} from './support/rar-builder.ts';

const bytesOf = (data: number[] | Uint8Array): Uint8Array => Uint8Array.from(data);
const read = (data: number[] | Uint8Array) => readRarListing(new BytesZipSource(bytesOf(data)));
const unreadable = (reason: UnreadableReason) => ({ name: 'ArchiveUnreadable', reason });
const filled = (length: number, value: number): number[] => new Array<number>(length).fill(value);
const names = (listing: { entries: { name: string }[] }): string[] => listing.entries.map((e) => e.name);

/** A source that counts how often the file is read. */
class CountingSource implements ZipSource {
  reads = 0;
  readonly #inner: BytesZipSource;
  constructor(bytes: Uint8Array) {
    this.#inner = new BytesZipSource(bytes);
  }
  withBytes<T>(body: (bytes: ZipBytes) => Promise<T>): Promise<T> {
    return this.#inner.withBytes((file) =>
      body({
        length: file.length,
        read: (start, count) => {
          this.reads++;
          return file.read(start, count);
        },
      }),
    );
  }
}

describe('RAR5', () => {
  test('lists each file with its name, checksum and size', async () => {
    const listing = await read(
      rar5Archive([rar5Main(), rar5File('001.jpg', { size: 1234, crc: 0xdeadbeef }), rar5File('sub/002.png', { size: 99, crc: 7 }), rar5End()]),
    );
    assert.equal(listing.kind, 'rar5');
    assert.deepEqual(names(listing), ['001.jpg', 'sub/002.png']);
    assert.equal(listing.entries[0].crc32, 0xdeadbeef);
    assert.equal(listing.entries[0].size, 1234);
    assert.equal(listing.entries[1].crc32, 7);
    assert.ok(listing.entries.every((e) => e.hasChecksum));
    assert.deepEqual([listing.solid, listing.volume, listing.headersEncrypted], [false, false, false]);
  });

  test('a size over 4 GB is read whole', async () => {
    const listing = await read(rar5Archive([rar5Main(), rar5File('big.jpg', { size: 5 * 1024 ** 3, crc: 1 }), rar5End()]));
    assert.equal(listing.entries[0].size, 5 * 1024 ** 3);
  });

  test('data areas are skipped by position, not read', async () => {
    const data = filled(1 << 20, 0);
    const source = new CountingSource(
      rar5Archive([rar5Main(), ...[0, 1, 2].map((i) => rar5File(`${i}.jpg`, { size: data.length, crc: i, data })), rar5End()]),
    );
    const listing = await readRarListing(source);
    assert.equal(listing.entries.length, 3);
    assert.equal(listing.entries[2].name, '2.jpg');
    // A read or so for each header, nothing for the 3 MB between them.
    assert.ok(source.reads < 12, `${source.reads} reads`);
  });

  test('names are UTF-8 with forward slashes', async () => {
    const listing = await read(rar5Archive([rar5Main(), rar5File('Café/страница 01.png', { crc: 1 }), rar5File('a\\b.jpg', { crc: 2 }), rar5End()]));
    assert.deepEqual(names(listing), ['Café/страница 01.png', 'a/b.jpg']);
  });

  test('a name that is not UTF-8 is read as far as it goes', async () => {
    const listing = await read(rar5Archive([rar5Main(), rar5File('', { rawName: [0x61, 0xff, 0x2e, 0x6a], crc: 1 }), rar5End()]));
    assert.ok(listing.entries[0].name.startsWith('a'));
    assert.ok(listing.entries[0].name.endsWith('.j'));
  });

  test('directories, links, encrypted files and missing checksums are marked', async () => {
    const listing = await read(
      rar5Archive([
        rar5Main(),
        rar5File('dir', { directory: true, crc: null }),
        rar5File('link.jpg', { link: true, crc: 1 }),
        rar5File('secret.jpg', { encrypted: true, crc: 1 }),
        rar5File('blake.jpg', { blake2: true, crc: null, size: 5 }),
        rar5File('plain.jpg', { crc: 1 }),
        rar5End(),
      ]),
    );
    const byName = new Map(listing.entries.map((e) => [e.name, e]));
    assert.equal(byName.get('dir')!.isDirectory, true);
    assert.equal(byName.get('link.jpg')!.isLink, true);
    assert.equal(byName.get('secret.jpg')!.encrypted, true);
    assert.equal(byName.get('blake.jpg')!.hasChecksum, false);
    const plain = byName.get('plain.jpg')!;
    assert.deepEqual([plain.isDirectory, plain.isLink, plain.encrypted, plain.hasChecksum], [false, false, false, true]);
  });

  test('solid, multi-volume and continued files are noted', async () => {
    assert.equal((await read(rar5Archive([rar5Main({ solid: true }), rar5End()]))).solid, true);

    const volume = await read(rar5Archive([rar5Main({ volume: true }), rar5File('a.jpg', { crc: 1, continuedInto: true }), rar5End()]));
    assert.equal(volume.volume, true);
    assert.equal(volume.entries[0].continued, true);

    const later = await read(rar5Archive([rar5Main({ volume: true }), rar5File('a.jpg', { crc: 1, continuedFrom: true }), rar5End()]));
    assert.equal(later.entries[0].continued, true);
  });

  test('an encrypted file list is noted, and nothing after it is read', async () => {
    const listing = await read(rar5Archive([rar5Main(), rar5EncryptionHeader(), filled(300, 0xab)]));
    assert.equal(listing.headersEncrypted, true);
    assert.equal(listing.entries.length, 0);
  });

  test('a RAR made with -hp starts with the encryption header', async () => {
    const listing = await read(rar5Archive([rar5EncryptionHeader(), filled(300, 0xab)]));
    assert.equal(listing.headersEncrypted, true);
    assert.equal(listing.entries.length, 0);
  });

  test('a block of a kind it does not know is skipped', async () => {
    const listing = await read(rar5Archive([rar5Main(), rar5Block(77, { body: [1, 2, 3], data: [9, 9, 9] }), rar5File('a.jpg', { crc: 1 }), rar5End()]));
    assert.deepEqual(names(listing), ['a.jpg']);
  });

  test('an archive with no end block, cut at a block, is accepted', async () => {
    assert.deepEqual(names(await read(rar5Archive([rar5Main(), rar5File('a.jpg', { crc: 1 })]))), ['a.jpg']);
  });

  test('nothing after the end block is read', async () => {
    const listing = await read(rar5Archive([rar5Main(), rar5File('a.jpg', { crc: 1 }), rar5End(), filled(50, 0xee)]));
    assert.equal(listing.entries.length, 1);
  });

  test('the places of the files that are not folders are counted in stored order', async () => {
    const listing = await read(
      rar5Archive([rar5Main(), rar5File('d', { directory: true, crc: null }), rar5File('b.jpg', { crc: 1 }), rar5File('a.jpg', { crc: 2 }), rar5End()]),
    );
    const places = ordinalsOf(listing);
    assert.deepEqual(
      listing.entries.map((e) => places.get(e)),
      [undefined, 0, 1],
    );
  });

  describe('is damaged when', () => {
    test('only the signature is there', async () => {
      await assert.rejects(read(rar5Signature), unreadable('damaged'));
    });

    test('the first block is not the main header', async () => {
      await assert.rejects(read(rar5Archive([rar5File('a.jpg', { crc: 1 }), rar5End()])), unreadable('damaged'));
    });

    test("a header's checksum is wrong", async () => {
      await assert.rejects(read(rar5Archive([rar5Main(), rar5File('a.jpg', { crc: 1, badCrc: true }), rar5End()])), unreadable('damaged'));
    });

    test('a header is cut short', async () => {
      const whole = rar5Archive([rar5Main(), rar5File('a.jpg', { crc: 1 })]);
      await assert.rejects(read(whole.subarray(0, whole.length - 3)), unreadable('damaged'));
    });

    test('a data area runs past the end of the file', async () => {
      const whole = rar5Archive([rar5Main(), rar5File('a.jpg', { crc: 1, data: filled(100, 0) }), rar5End()]);
      await assert.rejects(read(whole.subarray(0, whole.length - 60)), unreadable('damaged'));
    });

    test('a header says it is empty, or enormous', async () => {
      await assert.rejects(read([...rar5Signature, ...rar5Main(), 0, 0, 0, 0, 0, 1, 2, 3, 4]), unreadable('damaged'));
      await assert.rejects(read([...rar5Signature, ...rar5Main(), 0, 0, 0, 0, ...vint(10 * 1024 * 1024), 2, 0]), unreadable('damaged'));
    });
  });

  test('a file that is not a RAR is not supported', async () => {
    await assert.rejects(read(buildZip([{ name: 'a.jpg', data: 'x' }])), unreadable('notSupported'));
    await assert.rejects(read([...new TextEncoder().encode('plain text')]), unreadable('notSupported'));
    await assert.rejects(read([]), unreadable('notSupported'));
  });

  test('a file that has gone is a file system error, as for a zip', async () => {
    await assert.rejects(readRarListing(new FileZipSource('/nowhere/gone.cbr')), { code: 'ENOENT' });
  });
});

describe('RAR4', () => {
  // A name field as RAR stores one with a Unicode name: the plain name, a zero, then the encoded form.
  const stored = (plain: string, encoded: number[]): number[] => [...[...plain].map((c) => c.charCodeAt(0)), 0, ...encoded];
  const nameOf = async (plain: string, encoded: number[]): Promise<string> =>
    (await read(rar4Archive([rar4Main(), rar4File('', { rawName: stored(plain, encoded), unicode: true }), rar4End()]))).entries[0].name;

  test('lists each file with its name, checksum and size', async () => {
    const listing = await read(
      rar4Archive([rar4Main(), rar4File('001.jpg', { size: 1234, crc: 0xdeadbeef }), rar4File('sub/002.png', { size: 99, crc: 7 }), rar4End()]),
    );
    assert.equal(listing.kind, 'rar4');
    assert.deepEqual(names(listing), ['001.jpg', 'sub/002.png']);
    assert.equal(listing.entries[0].crc32, 0xdeadbeef);
    assert.equal(listing.entries[0].size, 1234);
    assert.equal(listing.entries[1].crc32, 7);
    assert.ok(listing.entries.every((e) => e.hasChecksum));
    assert.deepEqual([listing.solid, listing.volume, listing.headersEncrypted], [false, false, false]);
  });

  test('a size over 4 GB is read whole', async () => {
    const listing = await read(rar4Archive([rar4Main(), rar4File('big.jpg', { size: 5 * 1024 ** 3, crc: 1 }), rar4End()]));
    assert.equal(listing.entries[0].size, 5 * 1024 ** 3);
  });

  test('data areas are skipped by position, not read', async () => {
    const data = filled(1 << 20, 0);
    const source = new CountingSource(
      rar4Archive([rar4Main(), ...[0, 1, 2].map((i) => rar4File(`${i}.jpg`, { size: data.length, crc: i, data })), rar4End()]),
    );
    const listing = await readRarListing(source);
    assert.equal(listing.entries.length, 3);
    assert.ok(source.reads < 12, `${source.reads} reads`);
  });

  test('names without the Unicode flag are UTF-8 with forward slashes', async () => {
    const listing = await read(rar4Archive([rar4Main(), rar4File('Café/page 1.png', { crc: 1 }), rar4File('a\\b.jpg', { crc: 2 }), rar4End()]));
    assert.deepEqual(names(listing), ['Café/page 1.png', 'a/b.jpg']);
  });

  describe('Unicode names', () => {
    test('letters kept as they are, one byte each', async () => {
      assert.equal(await nameOf('e.jpg', [0x00, 0x00, 0xe9, 0x2e, 0x6a, 0x70, 0x00, 0x67]), 'é.jpg');
    });

    test('letters in a block of 256 given by a high byte', async () => {
      assert.equal(await nameOf('?.jpg', [0x04, 0x40, 0x36, 0x2e, 0x6a, 0x70, 0x00, 0x67]), 'ж.jpg');
    });

    test('two bytes each, which makes a pair for an emoji', async () => {
      assert.equal(await nameOf('?.jpg', [0x00, 0xa0, 0x3d, 0xd8, 0x00, 0xde, 0x2e, 0x6a, 0x00, 0x70, 0x67]), '😀.jpg');
    });

    test('a run copied from the plain name', async () => {
      assert.equal(await nameOf('e page.jpg', [0x00, 0x30, 0xe9, 0x07]), 'é page.jpg');
    });

    test('a run copied from the plain name and shifted', async () => {
      // Each letter plus one, in the block of 0x0400.
      assert.equal(await nameOf('abc', [0x04, 0xc0, 0x81, 0x01]), 'ѢѣѤ');
    });

    test('a name field with no zero is read as it is', async () => {
      const listing = await read(rar4Archive([rar4Main(), rar4File('plain.jpg', { crc: 1, unicode: true }), rar4End()]));
      assert.equal(listing.entries[0].name, 'plain.jpg');
    });

    test('an encoding that runs short stops at what it has', async () => {
      // The run says three letters are to be copied; the plain name has one.
      assert.equal(await nameOf('a', [0x00, 0x30, 0x41, 0x05]), 'A');
    });
  });

  test('directories, links, encrypted files and solid files are marked', async () => {
    const listing = await read(
      rar4Archive([
        rar4Main(),
        rar4File('dir', { directory: true }),
        rar4File('link.jpg', { host: 3, attributes: 0xa1ff }),
        rar4File('secret.jpg', { encrypted: true, crc: 1 }),
        rar4File('later.jpg', { solid: true, crc: 2 }),
        rar4File('plain.jpg', { crc: 3 }),
        rar4End(),
      ]),
    );
    const byName = new Map(listing.entries.map((e) => [e.name, e]));
    assert.equal(byName.get('dir')!.isDirectory, true);
    assert.equal(byName.get('link.jpg')!.isLink, true);
    assert.equal(byName.get('secret.jpg')!.encrypted, true);
    assert.equal(byName.get('later.jpg')!.encrypted, false);
    const plain = byName.get('plain.jpg')!;
    assert.deepEqual([plain.isDirectory, plain.isLink, plain.hasChecksum], [false, false, true]);
  });

  test('a Windows file with link-like attributes is not a link', async () => {
    const listing = await read(rar4Archive([rar4Main(), rar4File('a.jpg', { host: 2, attributes: 0xa1ff, crc: 1 }), rar4End()]));
    assert.equal(listing.entries[0].isLink, false);
  });

  test('solid, multi-volume and continued files are noted', async () => {
    assert.equal((await read(rar4Archive([rar4Main({ solid: true }), rar4End()]))).solid, true);

    const volume = await read(rar4Archive([rar4Main({ volume: true }), rar4File('a.jpg', { crc: 1, continuedInto: true }), rar4End()]));
    assert.equal(volume.volume, true);
    assert.equal(volume.entries[0].continued, true);

    const later = await read(rar4Archive([rar4Main({ volume: true }), rar4File('a.jpg', { crc: 1, continuedFrom: true }), rar4End()]));
    assert.equal(later.entries[0].continued, true);
  });

  test('an encrypted file list is noted, and nothing after it is read', async () => {
    const listing = await read(rar4Archive([rar4Main({ headersEncrypted: true }), filled(300, 0xab)]));
    assert.equal(listing.headersEncrypted, true);
    assert.equal(listing.entries.length, 0);
  });

  test('service blocks and unknown blocks are skipped by their size', async () => {
    const listing = await read(
      rar4Archive([
        rar4Main(),
        rar4Block(0x7a, 0x8000, { after: [...le32(10), ...filled(5, 1)], data: filled(10, 0) }),
        rar4Block(0x99, 0x0000, { after: [1, 2, 3] }),
        rar4File('a.jpg', { crc: 1 }),
        rar4End(),
      ]),
    );
    assert.deepEqual(names(listing), ['a.jpg']);
  });

  test('an archive with no end block, cut at a block, is accepted', async () => {
    assert.deepEqual(names(await read(rar4Archive([rar4Main(), rar4File('a.jpg', { crc: 1 })]))), ['a.jpg']);
  });

  test('nothing after the end block is read', async () => {
    const listing = await read(rar4Archive([rar4Main(), rar4File('a.jpg', { crc: 1 }), rar4End(), filled(50, 0xee)]));
    assert.equal(listing.entries.length, 1);
  });

  describe('is damaged when', () => {
    test('only the signature is there', async () => {
      await assert.rejects(read(rar4Signature), unreadable('damaged'));
    });

    test('the first block is not the main header', async () => {
      await assert.rejects(read(rar4Archive([rar4File('a.jpg', { crc: 1 }), rar4End()])), unreadable('damaged'));
    });

    test("a header's checksum is wrong", async () => {
      for (const bad of [rar4File('a.jpg', { crc: 1, badCrc: true }), rar4Block(0x7a, 0, { badCrc: true })]) {
        await assert.rejects(read(rar4Archive([rar4Main(), bad, rar4End()])), unreadable('damaged'));
      }
      await assert.rejects(read(rar4Archive([rar4Block(0x73, 0, { after: filled(6, 0), badCrc: true }), rar4End()])), unreadable('damaged'));
    });

    test('a header is cut short', async () => {
      const whole = rar4Archive([rar4Main(), rar4File('a.jpg', { crc: 1 })]);
      await assert.rejects(read(whole.subarray(0, whole.length - 3)), unreadable('damaged'));
      await assert.rejects(read(whole.subarray(0, 7 + 4)), unreadable('damaged'));
    });

    test('a data area runs past the end of the file', async () => {
      const whole = rar4Archive([rar4Main(), rar4File('a.jpg', { crc: 1, data: filled(100, 0) }), rar4End()]);
      await assert.rejects(read(whole.subarray(0, whole.length - 60)), unreadable('damaged'));
    });

    test('a header says it is smaller than its own fields', async () => {
      const broken = [...rar4Main()];
      // The size field is bytes 5 and 6 of a block.
      broken[5] = 3;
      await assert.rejects(read([...rar4Signature, ...broken]), unreadable('damaged'));
    });

    test('a name is longer than its header', async () => {
      const broken = [...rar4File('a.jpg', { crc: 1 })];
      // The name length field is at 26 and 27 of a file block.
      broken[26] = 200;
      await assert.rejects(read(rar4Archive([rar4Main(), broken, rar4End()])), unreadable('damaged'));
    });
  });

  test('RAR before version 3 is not supported', async () => {
    await assert.rejects(read([0x52, 0x45, 0x7e, 0x5e, ...filled(30, 0)]), unreadable('notSupported'));
  });
});
