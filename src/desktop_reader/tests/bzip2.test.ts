// The bzip2 decoder, against streams written by Python's own encoder
// (tests/fixtures/bzip2/). The data each holds is rebuilt below; the recipe that
// wrote them was: lines at level 1 (so it is several blocks), runs at level 9.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { bunzip2 } from '../src/main/archive/bzip2.ts';

const FIXTURES = join(dirname(fileURLToPath(import.meta.url)), 'fixtures/bzip2');
const load = (name: string): Uint8Array => new Uint8Array(readFileSync(join(FIXTURES, name)));

const lines = (): Uint8Array =>
  new TextEncoder().encode(Array.from({ length: 40000 }, (_, n) => `line ${n}\n`).join(''));

function runs(): Uint8Array {
  const parts: number[] = [];
  for (const n of [1, 2, 3, 4, 5, 6, 7, 255, 256, 259, 260, 1000, 70000]) {
    for (let i = 0; i < n; i++) parts.push(n % 251);
  }
  for (let b = 0; b < 256; b++) parts.push(b);
  return Uint8Array.from(parts);
}

test('several blocks of text come back exactly', () => {
  const packed = load('lines-multiblock.bz2');
  const out = bunzip2(packed);
  assert.equal(out.length, lines().length);
  assert.deepEqual(out, lines());
});

test('runs of every length, and every byte value, come back exactly', () => {
  assert.deepEqual(bunzip2(load('runs.bz2')), runs());
});

test('an empty stream is empty', () => {
  assert.equal(bunzip2(load('empty.bz2')).length, 0);
});

test('the size hint is only a first guess, too small or too big', () => {
  assert.deepEqual(bunzip2(load('runs.bz2'), 10), runs());
  assert.deepEqual(bunzip2(load('runs.bz2'), 10_000_000), runs());
});

test('a changed byte in the data is caught by the checksums', () => {
  const packed = load('runs.bz2');
  // Many positions, so that some land in the tables and some in the coded data.
  for (let at = 10; at < packed.length - 8; at += 37) {
    const bad = packed.slice();
    bad[at] ^= 0x10;
    assert.throws(() => bunzip2(bad), { name: 'FormatError' }, `byte ${at}`);
  }
});

test('a stream cut short is refused', () => {
  const packed = load('lines-multiblock.bz2');
  for (const length of [0, 3, 4, 20, 1000, packed.length - 1]) {
    assert.throws(() => bunzip2(packed.subarray(0, length)), { name: 'FormatError' }, `${length} bytes`);
  }
});

test('data that is not bzip2 is refused', () => {
  assert.throws(() => bunzip2(new TextEncoder().encode('PK not bzip2 at all')), { name: 'FormatError' });
  assert.throws(() => bunzip2(new TextEncoder().encode('BZh0 bad level')), { name: 'FormatError' });
});

test('a stream that unpacks past its limit is refused as soon as it gets there', () => {
  // 49 bytes that unpack to 10 MB of zeros.
  const bomb = load('zeros-10mb.bz2');
  assert.equal(bunzip2(bomb).length, 10_000_000);
  assert.equal(bunzip2(bomb, 0, 10_000_000).length, 10_000_000);
  assert.throws(() => bunzip2(bomb, 1024, 1024), { name: 'FormatError' });
  assert.throws(() => bunzip2(bomb, 0, 9_999_999), { name: 'FormatError' });
  assert.deepEqual(bunzip2(load('runs.bz2'), 0, runs().length), runs());
});
