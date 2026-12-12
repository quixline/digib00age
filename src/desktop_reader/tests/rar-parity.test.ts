// A CBR gives the fingerprint its pages would give as a CBZ, and the archives the app can't read say why.
// The samples were made by RAR itself (dev/tests/make_rar_fixtures.sh) and live with the mobile app; most hold
// the pages of the zip samples, so their expected values are the zip's, worked out apart from this code. The
// mobile app (rar_parity_test.dart) and the server (test_page_fingerprint.py) are tested against the same files.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { fingerprintOfFile, readComicPages, readRarPages } from '../src/main/archive/fingerprint.ts';
import { ordinalsOf } from '../src/main/archive/rar-reader.ts';
import { FileZipSource } from '../src/main/archive/zip-reader.ts';

const FIXTURES = join(dirname(fileURLToPath(import.meta.url)), '../../flutter_app/test/fixtures/fingerprint');
const expected: { fingerprints: Record<string, string>; unreadable: Record<string, string> } = JSON.parse(
  readFileSync(join(FIXTURES, 'expected_rar.json'), 'utf8'),
);
const zips: Record<string, string> = JSON.parse(readFileSync(join(FIXTURES, 'expected.json'), 'utf8'));
const at = (name: string): string => join(FIXTURES, name);

test('every sample has an expected result, and none is left over', () => {
  const samples = readdirSync(FIXTURES).filter((f) => f.endsWith('.cbr')).sort();
  assert.deepEqual([...Object.keys(expected.fingerprints), ...Object.keys(expected.unreadable)].sort(), samples);
});

for (const [name, code] of Object.entries(expected.fingerprints)) {
  test(`the fingerprint of ${name}`, async () => {
    assert.equal(await fingerprintOfFile(at(name)), code);
  });
}

for (const [name, reason] of Object.entries(expected.unreadable)) {
  test(`${name} is unreadable: ${reason}`, async () => {
    await assert.rejects(fingerprintOfFile(at(name)), { name: 'ArchiveUnreadable', reason });
  });
}

const TWINS = ['plain', 'mac_junk', 'nested_mixed_case', 'unicode_order', 'excluded_types', 'no_pages'];

test('a CBR and a CBZ of the same pages have one fingerprint, and the same pages', async () => {
  for (const name of TWINS) {
    assert.equal(name + '.cbz' in zips, true, name);
    const zip = await fingerprintOfFile(at(`${name}.cbz`));
    const zipPages = (await readComicPages(new FileZipSource(at(`${name}.cbz`)))).pages.size;
    for (const version of [4, 5]) {
      const file = `${name}_rar${version}.cbr`;
      assert.equal(await fingerprintOfFile(at(file)), zip, file);
      assert.equal((await readComicPages(new FileZipSource(at(file)))).pages.size, zipPages, file);
    }
  }
});

test('a solid RAR5 reads and says it is solid; a RAR4 that is not solid does not', async () => {
  const solid5 = await readRarPages(new FileZipSource(at('solid_rar5.cbr')));
  assert.equal(solid5.listing.solid, true);
  assert.equal(solid5.pages.size, 3);
  assert.equal((await readRarPages(new FileZipSource(at('plain_rar4.cbr')))).listing.solid, false);
});

test('the pages of a RAR can be found again by their place among the files', async () => {
  const { listing, pages } = await readRarPages(new FileZipSource(at('nested_mixed_case_rar5.cbr')));
  const places = ordinalsOf(listing);
  assert.equal(places.size, listing.entries.filter((e) => !e.isDirectory).length);
  for (const page of pages.values()) assert.equal(typeof places.get(page), 'number');
});

test('a zip called .cbr is read as the zip it is', async () => {
  const comic = await readComicPages(new FileZipSource(at('zip_named_cbr.cbr')));
  assert.equal(comic.kind, 'zip');
  assert.equal(comic.rar, undefined);
});
