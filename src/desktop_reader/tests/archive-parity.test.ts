// The fingerprint must equal the mobile app's, and so the server's, byte for byte.
// All three are tested against the same sample archives, which live with the mobile
// app (v2.8 Item 4); they are read from there, not copied.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { sniffArchive } from '../src/main/archive/archive-kind.ts';
import type { ArchiveKind } from '../src/main/archive/archive-kind.ts';
import { fingerprintOfFile, readPages } from '../src/main/archive/fingerprint.ts';
import { FileZipSource } from '../src/main/archive/zip-reader.ts';

const FIXTURES = join(dirname(fileURLToPath(import.meta.url)), '../../flutter_app/test/fixtures/fingerprint');
const expected: Record<string, string> = JSON.parse(readFileSync(join(FIXTURES, 'expected.json'), 'utf8'));

test('every sample has an expected fingerprint, and the other way round', () => {
  const samples = readdirSync(FIXTURES).filter((f) => f.endsWith('.cbz')).sort();
  assert.deepEqual(Object.keys(expected).sort(), samples);
  assert.equal(samples.length, 12);
});

for (const [name, code] of Object.entries(expected)) {
  test(`the fingerprint of ${name}`, async () => {
    assert.equal(await fingerprintOfFile(join(FIXTURES, name)), code);
  });
}

test('a comic with no pages has no pages to count, whatever its fingerprint', async () => {
  const pages = await readPages(new FileZipSource(join(FIXTURES, 'no_pages.cbz')));
  assert.equal(pages.size, 0);
});

test('the page counts agree with the server\'s own rules on every sample', async () => {
  // Counted with backend/page_fingerprint.py (its _name and _is_page) over each sample.
  const counts: Record<string, number> = {
    'backslashes.cbz': 3,
    'cp437_name.cbz': 3,
    'excluded_types.cbz': 3,
    'mac_junk.cbz': 3,
    'malformed_names.cbz': 4,
    'nested_mixed_case.cbz': 4,
    'no_pages.cbz': 0,
    'plain.cbz': 3,
    'repeated_name.cbz': 2,
    'unflagged_utf8.cbz': 3,
    'unicode_order.cbz': 5,
    'zip64.cbz': 3,
  };
  assert.deepEqual(Object.keys(counts).sort(), Object.keys(expected).sort());
  for (const [name, count] of Object.entries(counts)) {
    const pages = await readPages(new FileZipSource(join(FIXTURES, name)));
    assert.equal(pages.size, count, name);
  }
});

// The kind of every sample, RAR ones included, from its first bytes. (RAR fingerprints are
// tested in rar-parity.test.ts.)
for (const file of readdirSync(FIXTURES).filter((f) => /\.(cbz|cbr)$/.test(f))) {
  const kind: ArchiveKind = file === 'zip_named_cbr.cbr' || file.endsWith('.cbz')
    ? 'zip'
    : file.endsWith('_rar4.cbr')
      ? 'rar4'
      : 'rar5';
  test(`${file} is told to be ${kind} by its first bytes`, async () => {
    assert.equal(await sniffArchive(new FileZipSource(join(FIXTURES, file))), kind);
  });
}

test('readPages is for zips: a RAR is refused there as not supported, not as damaged', async () => {
  for (const file of ['plain_rar4.cbr', 'plain_rar5.cbr']) {
    await assert.rejects(readPages(new FileZipSource(join(FIXTURES, file))), { name: 'ArchiveUnreadable', reason: 'notSupported' });
  }
});

test('a zip with a .cbr name is read as the zip it is', async () => {
  const pages = await readPages(new FileZipSource(join(FIXTURES, 'zip_named_cbr.cbr')));
  assert.ok(pages.size > 0);
});
