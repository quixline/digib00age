// A comic's ComicInfo.xml, read on this PC and kept with its card details (v2.18 Item 6).
import { test } from 'node:test';
import type { TestContext } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { isComicInfoName, MAX_COMIC_INFO_BYTES, parseComicInfo, pickComicInfo, readSavedComicInfo, savedComicInfo } from '../src/main/library/comic-info.ts';
import { DeviceStore } from '../src/main/library/device-store.ts';
import { FileDetailsReader, inspectComic } from '../src/main/library/file-details.ts';
import { buildZip } from './support/zip-builder.ts';
import { comicInfoTitle } from '../src/renderer/src/local/localissue.ts';

const bytes = (s: string) => new TextEncoder().encode(s);
const xml = (inner: string) => bytes(`<?xml version="1.0" encoding="utf-8"?>\n<ComicInfo xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">${inner}</ComicInfo>`);

function scratch(t: TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), 'db00-reader-comicinfo-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

const FULL = `<Series>Judge Dredd</Series><Number>1</Number><Title>The Cursed Earth</Title><Volume>2</Volume>
  <Publisher>Rebellion</Publisher><Year>1978</Year><Format>Trade Paperback</Format><Genre>Action, Science Fiction ,</Genre>
  <Writer>Pat Mills</Writer><Penciller>Mike McMahon</Penciller><Summary>Across the wastes.</Summary>
  <AgeRating>Teen</AgeRating><LanguageISO>en</LanguageISO><PageCount>24</PageCount>`;

test('the plain fields are read, the Penciller is the artist and genres are split', () => {
  assert.deepEqual(parseComicInfo(xml(FULL)), {
    series: 'Judge Dredd',
    number: '1',
    title: 'The Cursed Earth',
    volume: 2,
    publisher: 'Rebellion',
    year: 1978,
    format: 'Trade Paperback',
    genres: ['Action', 'Science Fiction'],
    writer: 'Pat Mills',
    artist: 'Mike McMahon',
    summary: 'Across the wastes.',
    ageRating: 'Teen',
    language: 'en',
    pageCount: 24,
  });
});

test('a file that declares a DTD or entities is refused whole', () => {
  assert.equal(parseComicInfo(bytes(`<?xml version="1.0"?><!DOCTYPE ComicInfo [<!ENTITY x "boom">]><ComicInfo><Series>&x;</Series></ComicInfo>`)), null);
  assert.equal(parseComicInfo(bytes(`<!ENTITY x SYSTEM "file:///etc/passwd"><ComicInfo><Series>A</Series></ComicInfo>`)), null);
});

test('references: the five named and numbered ones are read, others left as typed; CDATA is kept as written', () => {
  const info = parseComicInfo(xml('<Series>Tom &amp; Jerry &#x2014; &#169; &nbsp;</Series><Summary><![CDATA[<b>bold</b> &amp;]]> and &lt;i&gt;</Summary>'));
  assert.equal(info?.series, 'Tom & Jerry \u2014 \u00a9 &nbsp;');
  assert.equal(info?.summary, '<b>bold</b> &amp; and <i>');
});

test('nothing worth keeping, a different root or too big a file is no ComicInfo', () => {
  assert.equal(parseComicInfo(xml('<AgeRating>Unknown</AgeRating><PageCount>3</PageCount>')), null);
  assert.equal(parseComicInfo(bytes('<Other><Series>A</Series></Other>')), null);
  assert.equal(parseComicInfo(bytes('not xml at all')), null);
  const big = new Uint8Array(MAX_COMIC_INFO_BYTES + 1);
  assert.equal(parseComicInfo(big), null);
});

test('Unknown age rating is none, bad numbers are dropped, the first of a field counts, and a long field is cut', () => {
  const info = parseComicInfo(xml(`<Series>First</Series><Series>Second</Series><Year>19x8</Year><Volume>0</Volume><AgeRating>Unknown</AgeRating><Summary>${'a'.repeat(25000)}</Summary>`));
  assert.equal(info?.series, 'First');
  assert.equal(info?.year, null);
  assert.equal(info?.volume, null);
  assert.equal(info?.ageRating, null);
  assert.equal(info?.summary?.length, 20000);
});

// Each of these made the reader scan the rest of the file again from every "<" (security review, 28 December 2026).
const SLOW: [string, string][] = [
  ['open tags', '<a>'],
  ['open tags of different names', '#'],
  ['tags that never end', '<a '],
  ['bare <', '<'],
  ['comments', '<!--'],
  ['CDATA', '<![CDATA['],
  ['roots', '<ComicInfo>'],
  ['roots that never end', '<ComicInfo '],
  ['end tags that never end', '</Series '],
];
for (const [what, piece] of SLOW) {
  test(`a file full of ${what} is read in one pass`, () => {
    const count = Math.floor((256 * 1024) / Math.max(piece.length, 5));
    const fill = piece === '#' ? Array.from({ length: count }, (_, i) => `<a${i}>`).join('') : piece.repeat(count);
    for (const shape of [`<Series>A</Series>${fill}`, `<Series>A</Series><Summary>${fill}</Summary>`, `<Series>A</Series><Summary>${fill}`]) {
      const started = performance.now();
      parseComicInfo(bytes(`<ComicInfo>${shape}</ComicInfo>`));
      parseComicInfo(bytes(`<ComicInfo>${shape}`));
      assert.ok(performance.now() - started < 1000, `took ${Math.round(performance.now() - started)} ms`);
    }
  });
}

test('an empty tag takes nothing from the ones after it, and a tag inside another is not a field', () => {
  const info = parseComicInfo(xml('<Title /><Notes>see <Series>Z</Series></Notes><Series>X</Series><Title>Y</Title><Web>'));
  assert.equal(info?.series, 'X');
  assert.equal(info?.title, 'Y');
});

test('a field with stray marks in it is read as before', () => {
  const info = parseComicInfo(xml('<Series lang="en">A <b>big</b> one</Series ><Summary>1 < 2, <br> and <![CDATA[open</Summary>'));
  assert.equal(info?.series, 'A big one');
  assert.equal(info?.summary, '1  and <![CDATA[open');
});

test('only the Summary may be long, a cut never splits a character, and there are 50 genres at most', () => {
  const emoji = `x${'\u{1F600}'.repeat(20000)}`;
  const genres = Array.from({ length: 400 }, (_, i) => String(i % 10)).join(',');
  const info = parseComicInfo(xml(`<Series>${emoji}</Series><Summary>${emoji}</Summary><Genre>${genres}</Genre>`))!;
  assert.equal(info.series?.length, 999);
  assert.equal(info.summary?.length, 19999);
  // Half a character doesn't survive being written out.
  for (const field of [info.series!, info.summary!]) assert.equal(new TextDecoder().decode(bytes(field)), field);
  assert.equal(info.genres.length, 50);
});

test('the title reads "Series: Title #N", or what there is of it', () => {
  const info = parseComicInfo(xml(FULL))!;
  assert.equal(comicInfoTitle(info), 'Judge Dredd: The Cursed Earth #1');
  assert.equal(comicInfoTitle({ ...info, title: 'Judge Dredd' }), 'Judge Dredd #1');
  assert.equal(comicInfoTitle({ ...info, series: null, title: null }), null);
});

test('the copy nearest the top of the archive is the one read, whatever its case', () => {
  assert.equal(isComicInfoName('a/b/COMICINFO.XML'), true);
  assert.equal(isComicInfoName('comicinfo.xml.bak'), false);
  assert.equal(pickComicInfo([{ name: 'deep/down/ComicInfo.xml' }, { name: 'x/comicinfo.xml' }, { name: '001.jpg' }])?.name, 'x/comicinfo.xml');
  assert.equal(pickComicInfo([{ name: '001.jpg' }]), null);
});

test('what is kept reads back, "looked and found none" is "", and a damaged copy is dropped', () => {
  const info = parseComicInfo(xml(FULL))!;
  assert.deepEqual(readSavedComicInfo(savedComicInfo(info)), info);
  assert.equal(savedComicInfo(null), '');
  assert.equal(readSavedComicInfo(''), null);
  assert.equal(readSavedComicInfo('{not json'), null);
  assert.deepEqual(readSavedComicInfo('{"series":5,"genres":["A",3,""],"year":"1978"}')?.genres, ['A']);
});

const comicWith = (info: string | null, name = 'ComicInfo.xml') =>
  buildZip([
    { name: '001.jpg', data: 'page one', method: 8 },
    { name: '002.jpg', data: 'page two', method: 8 },
    ...(info === null ? [] : [{ name, data: info, method: 8 }]),
  ]);

test("a zip's ComicInfo is read with its details, and is not a page", async (t) => {
  const file = join(scratch(t), 'a.cbz');
  writeFileSync(file, comicWith(new TextDecoder().decode(xml(FULL))));
  const facts = await inspectComic(file);
  assert.equal(facts.pageCount, 2);
  assert.equal(facts.comicInfo?.series, 'Judge Dredd');
  writeFileSync(file, comicWith(null));
  assert.equal((await inspectComic(file)).comicInfo, null);
});

test('details saved before ComicInfo was read gain it once, with the cover left as it was', async (t) => {
  const dir = scratch(t);
  const file = join(dir, 'a.cbz');
  writeFileSync(file, comicWith(new TextDecoder().decode(xml(FULL))));
  const cover = join(dir, 'cover.png');
  writeFileSync(cover, 'png');
  const store = new DeviceStore(':memory:');
  const made: string[] = [];
  const reader = new FileDetailsReader(store, { makeCover: async (fp) => (made.push(fp), cover) });
  const first = await reader.read(file, 7, 9);
  assert.equal(first?.comicInfo?.publisher, 'Rebellion');
  assert.equal(made.length, 1);

  // As an older version would have kept it: no ComicInfo looked at.
  store.saveDetails({ ...first!, comicInfo: null, comicInfoRead: false });
  assert.equal(store.details(file)?.comicInfoRead, false);
  const again = await reader.read(file, 7, 9);
  assert.equal(again?.comicInfo?.publisher, 'Rebellion');
  assert.equal(again?.coverPath, cover);
  assert.equal(made.length, 1, 'no new cover was made');
  assert.equal(store.details(file)?.comicInfoRead, true);
});
