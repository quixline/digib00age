// The Local files sort bar (v2.18 Item 7).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { clearLocalAll, clearLocalChip, LOCAL_DEFAULT, localChips, localFilterOptions, organiseLocal, recallLocalOrganise, withLocalSort } from '../src/renderer/src/local/localsort.ts';
import type { LocalOrganise } from '../src/renderer/src/local/localsort.ts';
import { buildCard, gatherEntries } from '../src/main/library/local-files.ts';
import type { ComicInfo, LocalFile } from '../src/shared/types.ts';

const info = (over: Partial<ComicInfo> = {}): ComicInfo => ({
  series: null, number: null, title: null, volume: null, publisher: null, year: null, format: null, genres: [], writer: null, artist: null,
  summary: null, ageRating: null, language: null, pageCount: null, ...over,
});
const file = (name: string, over: Partial<LocalFile> = {}): LocalFile => ({
  location: `D:\\Comics\\${name}.cbz`, title: name, fileName: `${name}.cbz`, where: 'On this PC · D:\\Comics', status: 'deviceOnly', issueId: null, fromServer: null,
  folder: 'D:\\Comics', path: '', opened: false, size: 1, pageCount: 24, cover: null, fingerprint: 'f'.repeat(64), currentPage: 0, readState: 'unread', lastReadAt: null,
  supported: true, checking: false, missing: false, unreadable: null, comicInfo: null, added: null, ...over,
});
const names = (files: LocalFile[]) => files.map((f) => f.title);
const bar = (over: Partial<LocalOrganise>): LocalOrganise => ({ ...LOCAL_DEFAULT, ...over });

const fav = { series: null, number: null, publisher: null, year: null, favourite: true, rating: null, queued: false, checkedAt: null, stale: false };
const FILES = [
  file('Bravo', { lastReadAt: '2026-12-01T10:00:00Z', added: 300, comicInfo: info({ year: 1978, format: 'Series', genres: ['Action', 'Science Fiction'] }) }),
  file('alpha', { added: 100, comicInfo: info({ year: 2016, format: 'Limited Series', genres: ['Action'] }), status: 'serverAndDevice', fromServer: fav }),
  file('Charlie', { lastReadAt: '2026-12-20T10:00:00Z', added: null }),
  file('The Delta', { comicInfo: info({ series: 'Delta', title: 'Delta', number: '2', year: 1978 }), added: 200 }),
];

test('as the page has always listed them by default: the last read first, then the rest A to Z', () => {
  assert.deepEqual(names(organiseLocal(FILES, LOCAL_DEFAULT)), ['Charlie', 'Bravo', 'alpha', 'The Delta']);
});

test('A–Z goes by the title the card shows, not the case or a leading "The", and turns round', () => {
  assert.deepEqual(names(organiseLocal(FILES, bar({ sort: 'alpha', desc: false }))), ['alpha', 'Bravo', 'Charlie', 'The Delta']);
  assert.deepEqual(names(organiseLocal(FILES, bar({ sort: 'alpha', desc: true }))), ['The Delta', 'Charlie', 'Bravo', 'alpha']);
});

test('recently added and year: what isn’t known goes last, whichever way it runs', () => {
  assert.deepEqual(names(organiseLocal(FILES, bar({ sort: 'added', desc: true }))), ['Bravo', 'The Delta', 'alpha', 'Charlie']);
  assert.deepEqual(names(organiseLocal(FILES, bar({ sort: 'added', desc: false }))), ['alpha', 'The Delta', 'Bravo', 'Charlie']);
  assert.deepEqual(names(organiseLocal(FILES, bar({ sort: 'year', desc: false }))), ['Bravo', 'The Delta', 'alpha', 'Charlie'], 'a tie by title');
  assert.deepEqual(names(organiseLocal(FILES, bar({ sort: 'year', desc: true }))), ['alpha', 'Bravo', 'The Delta', 'Charlie']);
});

test('the filters: format, genre and year from ComicInfo; Favourites keeps matched favourites only', () => {
  assert.deepEqual(names(organiseLocal(FILES, bar({ sort: 'alpha', desc: false, year: '1978' }))), ['Bravo', 'The Delta']);
  assert.deepEqual(names(organiseLocal(FILES, bar({ sort: 'alpha', desc: false, genre: 'Action' }))), ['alpha', 'Bravo']);
  assert.deepEqual(names(organiseLocal(FILES, bar({ format: 'Series' }))), ['Bravo']);
  assert.deepEqual(names(organiseLocal(FILES, bar({ favourites: true }))), ['alpha']);
});

test('the menus offer every value there is, years newest first', () => {
  assert.deepEqual(localFilterOptions(FILES), { formats: ['Limited Series', 'Series'], genres: ['Action', 'Science Fiction'], years: ['2016', '1978'] });
  assert.deepEqual(localFilterOptions([]), { formats: [], genres: [], years: [] });
});

test('chips in the bar’s order, one cleared at a time, and Clear all keeps the sort', () => {
  const o = bar({ sort: 'year', favourites: true, format: 'Series', genre: 'Action', year: '1978' });
  assert.deepEqual(localChips(o).map((c) => c.label), ['Favourites', 'Format: Series', 'Genre: Action', 'Year: 1978']);
  assert.equal(clearLocalChip(o, 'favourites').favourites, false);
  assert.equal(clearLocalChip(o, 'genre').genre, '');
  assert.deepEqual(clearLocalAll(o), bar({ sort: 'year' }));
  assert.deepEqual(localChips(LOCAL_DEFAULT), []);
});

test('a sort chosen from the menu comes its own way round, the filters kept', () => {
  assert.deepEqual(withLocalSort(bar({ genre: 'Action' }), 'alpha'), bar({ sort: 'alpha', desc: false, genre: 'Action' }));
  assert.deepEqual(withLocalSort(bar({ sort: 'alpha', desc: false }), 'added'), bar({ sort: 'added', desc: true }));
});

test('the bar is kept between runs, and what can’t be understood is put back to the start', () => {
  assert.deepEqual(recallLocalOrganise(JSON.stringify(bar({ sort: 'alpha', desc: false, genre: 'Action' }))), bar({ sort: 'alpha', desc: false, genre: 'Action' }));
  assert.deepEqual(recallLocalOrganise(null), LOCAL_DEFAULT);
  assert.deepEqual(recallLocalOrganise('{oops'), LOCAL_DEFAULT);
  assert.deepEqual(recallLocalOrganise('{"sort":"rm -rf","desc":"yes","favourites":1,"year":1978}'), LOCAL_DEFAULT);
});

test('a card says when it came onto the list: opened, or the file’s own time in a folder', () => {
  const entries = gatherEntries(
    [{ location: '/o/a.cbz', name: 'a.cbz', addedAt: 555 }],
    [{ tree: '/c', file: { location: '/c/b.cbz', name: 'b.cbz', path: '', size: 5, modified: 777 } }],
    [{ tree: '/c', name: 'c', addedAt: 1 }],
    () => true,
  );
  const none = { details: () => null, comic: () => null, match: () => undefined, issue: () => null, unreadable: () => null, missing: () => false } as never;
  assert.deepEqual(entries.map((e) => buildCard(e, none, (f) => f).added), [777, 555]);
});
