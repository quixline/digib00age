// What the organising bar does to the cards (v2.12 Item 4, step 2). The rules are the web library's.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  activeChips,
  clearAll,
  clearChip,
  folderCountWords,
  folderFileAsCard,
  inferMonths,
  FOLDER_SORTS,
  itemCount,
  organiseFolder,
  countWords,
  DEFAULT_ORGANISE,
  filterOptions,
  groupCards,
  isFlat,
  scopeLabel,
  issueAsCard,
  numberSortKey,
  SERIES_DEFAULT,
  stripCount,
  stripProgress,
  barPercent,
  sideStyle,
  organise,
  pageCount,
  pageWindow,
  progressPercent,
  readState,
  rowFigure,
  screenPool,
  titleCount,
  titleSortKey,
} from '../src/renderer/src/browse/organise.ts';
import { plainProblem } from '../src/renderer/src/browse/problem.ts';
import type { Organise } from '../src/renderer/src/browse/organise.ts';
import type { LibraryCard } from '../src/shared/types.ts';

let next = 1;
function card(over: Partial<LibraryCard> = {}): LibraryCard {
  const id = next++;
  return {
    id,
    name: `Series ${id}`,
    publisher: null,
    year: null,
    genres: [],
    formats: [],
    ageRatings: [],
    writers: [],
    hasBw: false,
    issueCount: 1,
    unreadCount: 1,
    readCount: 0,
    readingCount: 0,
    matchUnread: true,
    matchReading: false,
    matchRead: false,
    favourite: false,
    flagged: false,
    rating: null,
    cover: null,
    formatGroup: 'Series',
    summary: null,
    pageCount: null,
    currentPage: 0,
    seriesPercent: null,
    linkAsIssue: false,
    number: null,
    latestYear: null,
    latestMonth: null,
    addedAt: 0,
    searchRank: null,
    ...over,
  };
}
const names = (cards: LibraryCard[]) => cards.map((c) => c.name);
const bar = (over: Partial<Organise> = {}): Organise => ({ ...DEFAULT_ORGANISE, ...over });

test('each screen takes the cards the web gives it', () => {
  const series = card({ name: 'S', formatGroup: 'Series' });
  const single = card({ name: 'P', formatGroup: 'Singles' });
  const reading = card({ name: 'R', matchUnread: false, matchReading: true });
  const read = card({ name: 'D', matchUnread: false, matchRead: true });
  const all = [series, single, reading, read];
  assert.deepEqual(names(screenPool({ kind: 'browse', list: 'all' }, all)), ['S', 'P', 'R', 'D']);
  assert.deepEqual(names(screenPool({ kind: 'browse', list: 'series' }, all)), ['S', 'R', 'D']);
  assert.deepEqual(names(screenPool({ kind: 'browse', list: 'singles' }, all)), ['P']);
  assert.deepEqual(names(screenPool({ kind: 'browse', list: 'unread' }, all)), ['S', 'P']);
  assert.deepEqual(names(screenPool({ kind: 'browse', list: 'reading' }, all)), ['R']);
  assert.deepEqual(names(screenPool({ kind: 'browse', list: 'read' }, all)), ['D']);
  // A Libraries tab is already the server's own selection, and is not split by kind.
  const tab = { id: 1, name: 'Indie', viewMode: 'flat', basisType: 'folder' } as const;
  assert.deepEqual(names(screenPool({ kind: 'library', tab }, all)), ['S', 'P', 'R', 'D']);
});

test('the flat screens count comics, Series and Singles count cards', () => {
  const tab = { id: 1, name: 'Indie', viewMode: 'flat', basisType: 'folder' } as const;
  assert.ok(isFlat({ kind: 'browse', list: 'all' }));
  assert.ok(isFlat({ kind: 'browse', list: 'unread' }));
  assert.ok(isFlat({ kind: 'library', tab }));
  assert.ok(!isFlat({ kind: 'browse', list: 'series' }));
  assert.ok(!isFlat({ kind: 'browse', list: 'singles' }));
  const cards = [card({ issueCount: 12 }), card({ issueCount: 0 }), card({ issueCount: 3 })];
  assert.equal(titleCount(cards, true), '16 Titles');
  assert.equal(titleCount(cards, false), '3 Titles');
  assert.equal(titleCount([card()], false), '1 Title');
  assert.equal(titleCount([card({ issueCount: 5296 })], true), '5,296 Titles');
});

test('A–Z ignores a leading quote, The, A and An', () => {
  assert.equal(titleSortKey('The Quiet Orbit'), 'quiet orbit');
  assert.equal(titleSortKey('"Quoted"'), 'quoted"');
  assert.equal(titleSortKey('A Dream'), 'dream');
  assert.equal(titleSortKey('An End'), 'end');
  assert.equal(titleSortKey('Another'), 'another');
  const cards = [card({ name: 'The Quiet Orbit' }), card({ name: 'A Dream' }), card({ name: 'Saltmarsh' }), card({ name: 'Brass Sparrow' })];
  assert.deepEqual(names(organise(cards, bar())), ['Brass Sparrow', 'A Dream', 'The Quiet Orbit', 'Saltmarsh']);
  assert.deepEqual(names(organise(cards, bar({ desc: true }))), ['Saltmarsh', 'The Quiet Orbit', 'A Dream', 'Brass Sparrow']);
});

test('Newest is the newest issue\'s year then month, Recent the latest date added, and ties go A–Z either way', () => {
  const a = card({ name: 'A', latestYear: 2020, latestMonth: 3, addedAt: 300 });
  const b = card({ name: 'B', latestYear: 2020, latestMonth: 11, addedAt: 100 });
  const c = card({ name: 'C', latestYear: 2019, latestMonth: 12, addedAt: 200 });
  const d = card({ name: 'D', latestYear: null, latestMonth: null, addedAt: 0 });
  assert.deepEqual(names(organise([a, b, c, d], bar({ sort: 'newest' }))), ['D', 'C', 'A', 'B']);
  assert.deepEqual(names(organise([a, b, c, d], bar({ sort: 'newest', desc: true }))), ['B', 'A', 'C', 'D']);
  assert.deepEqual(names(organise([a, b, c, d], bar({ sort: 'recent', desc: true }))), ['A', 'C', 'B', 'D']);
  const tied = [card({ name: 'Zed', issueCount: 5 }), card({ name: 'Ace', issueCount: 5 }), card({ name: 'Mid', issueCount: 9 })];
  assert.deepEqual(names(organise(tied, bar({ sort: 'issues' }))), ['Ace', 'Zed', 'Mid']);
  assert.deepEqual(names(organise(tied, bar({ sort: 'issues', desc: true }))), ['Mid', 'Ace', 'Zed']);
  const pages = [card({ name: 'Long', pageCount: 200 }), card({ name: 'Short', pageCount: 20 }), card({ name: 'None' })];
  assert.deepEqual(names(organise(pages, bar({ sort: 'pages' }))), ['None', 'Short', 'Long']);
});

test('the filters narrow the cards, and each one is the web\'s rule', () => {
  const cards = [
    card({ name: 'A', genres: ['Sci-Fi', 'Noir'], formats: ['Trade'], ageRatings: ['Teen'], year: 1994, hasBw: true, rating: 3, favourite: true }),
    card({ name: 'B', genres: ['Noir'], formats: ['Single'], ageRatings: ['Mature'], year: 2001, rating: 5, flagged: true }),
    card({ name: 'C', genres: [], year: null }),
  ];
  const only = (o: Partial<Organise>) => names(organise(cards, bar(o)));
  assert.deepEqual(only({ genre: 'Noir' }), ['A', 'B']);
  assert.deepEqual(only({ genre: 'Sci-Fi' }), ['A']);
  assert.deepEqual(only({ format: 'Single' }), ['B']);
  assert.deepEqual(only({ rating: 'Teen' }), ['A']);
  assert.deepEqual(only({ decade: '1990' }), ['A']);
  assert.deepEqual(only({ decade: '2000' }), ['B']);
  assert.deepEqual(only({ year: '2001' }), ['B']);
  assert.deepEqual(only({ bw: 'yes' }), ['A']);
  assert.deepEqual(only({ bw: 'no' }), ['B', 'C']);
  assert.deepEqual(only({ stars: 5 }), ['B']);
  assert.deepEqual(only({ stars: 1 }), []);
  assert.deepEqual(only({ favourites: true }), ['A']);
  assert.deepEqual(only({ flagged: true }), ['B']);
  assert.deepEqual(only({ genre: 'Noir', favourites: true }), ['A']);
  assert.deepEqual(only({}), ['A', 'B', 'C']);
});

test('organising never changes the cards it was given', () => {
  const cards = [card({ name: 'B' }), card({ name: 'A' })];
  organise(cards, bar());
  assert.deepEqual(names(cards), ['B', 'A']);
});

test('the dropdowns offer what the cards have: genres and formats A to Z, years and decades newest first', () => {
  const cards = [
    card({ genres: ['Noir', 'Crime'], formats: ['Trade'], ageRatings: ['Teen'], year: 1994 }),
    card({ genres: ['Crime'], formats: ['Single', 'Trade'], ageRatings: ['Mature', 'Teen'], year: 2003 }),
    card({ year: 2001 }),
    card({ year: null }),
  ];
  assert.deepEqual(filterOptions(cards), {
    genres: ['Crime', 'Noir'],
    formats: ['Single', 'Trade'],
    decades: ['2000', '1990'],
    years: ['2003', '2001', '1994'],
    ratings: ['Mature', 'Teen'],
  });
});

test('grouping puts each card under its first genre, writer or format, headings in the order they turn up', () => {
  const cards = [
    card({ name: 'A', year: 2020, genres: ['Noir', 'Crime'], publisher: 'X', writers: ['Wu'], formats: ['Trade'] }),
    card({ name: 'B', year: 2019, genres: ['Crime'] }),
    card({ name: 'C', year: 2020, genres: ['Noir'], publisher: 'X' }),
  ];
  const shape = (by: Parameters<typeof groupCards>[1]) => groupCards(cards, by).map((g) => `${g.name}:${names(g.cards).join('')}`);
  assert.deepEqual(shape(''), [':ABC']);
  assert.deepEqual(shape('year'), ['2020:AC', '2019:B']);
  assert.deepEqual(shape('genre'), ['Noir:AC', 'Crime:B']);
  assert.deepEqual(shape('publisher'), ['X:AC', 'Unknown:B']);
  assert.deepEqual(shape('writer'), ['Wu:A', 'Unknown:BC']);
  assert.deepEqual(shape('format'), ['Trade:A', 'Unknown:BC']);
});

test('a chip for each setting, each clearing only itself, and Clear All keeps the sort', () => {
  assert.deepEqual(activeChips(DEFAULT_ORGANISE), []);
  const set = bar({ sort: 'newest', desc: true, stars: 3, favourites: true, flagged: true, groupBy: 'year', genre: 'Sci-Fi', format: 'Trade', decade: '1990', year: '1994', rating: 'Teen', bw: 'no' });
  assert.deepEqual(
    activeChips(set).map((c) => c.label),
    ['Rated: ★ 3', 'Favourites', 'Flagged', 'Group: Year', 'Genre: Sci-Fi', 'Format: Trade', 'Decade: 1990s', 'Year: 1994', 'Rating: Teen', 'B&W: No'],
  );
  const without = clearChip(set, 'genre');
  assert.equal(without.genre, '');
  assert.deepEqual(activeChips(without).map((c) => c.id), ['stars', 'favourites', 'flagged', 'groupBy', 'format', 'decade', 'year', 'rating', 'bw']);
  assert.equal(clearChip(set, 'stars').stars, null);
  assert.equal(clearChip(set, 'favourites').favourites, false);
  assert.equal(clearChip(set, 'groupBy').groupBy, '');
  const cleared = clearAll(set);
  assert.deepEqual(activeChips(cleared), []);
  assert.deepEqual([cleared.sort, cleared.desc], ['newest', true]);
});

test('page numbers: all of them up to seven, then the ends and two either side of this page', () => {
  assert.equal(pageCount(0, 25), 1);
  assert.equal(pageCount(25, 25), 1);
  assert.equal(pageCount(26, 25), 2);
  assert.deepEqual(pageWindow(1, 1), [1]);
  assert.deepEqual(pageWindow(3, 7), [1, 2, 3, 4, 5, 6, 7]);
  assert.deepEqual(pageWindow(1, 20), [1, 2, 3, 20]);
  assert.deepEqual(pageWindow(10, 20), [1, 8, 9, 10, 11, 12, 20]);
  assert.deepEqual(pageWindow(20, 20), [1, 18, 19, 20]);
});

test('read state and progress follow the web card', () => {
  assert.equal(readState(card({ issueCount: 4, readCount: 4 })), 'read');
  assert.equal(readState(card({ issueCount: 4, readCount: 1 })), 'progress');
  assert.equal(readState(card({ issueCount: 4, readingCount: 1 })), 'progress');
  assert.equal(readState(card({ issueCount: 4 })), 'unread');
  assert.equal(readState(card({ issueCount: 0 })), 'unread');
  assert.equal(progressPercent(card({ issueCount: 4, readCount: 1 })), 25);
  assert.equal(progressPercent(card({ formatGroup: 'Singles', issueCount: 1, pageCount: 40, currentPage: 10 })), 25);
  assert.equal(progressPercent(card({ linkAsIssue: true, issueCount: 3, pageCount: 20, currentPage: 40 })), 100);
  assert.equal(progressPercent(card({ issueCount: 0 })), 0);
  // The server's figure counts part-read issues; a single issue still goes by its own pages.
  assert.equal(progressPercent(card({ issueCount: 4, readCount: 1, seriesPercent: 38 })), 38);
  assert.equal(progressPercent(card({ formatGroup: 'Singles', pageCount: 40, currentPage: 10, seriesPercent: 38 })), 25);
});

test('the bar at the foot of a cover is full when read, as far as it has got when part-read, and absent when unread', () => {
  assert.equal(barPercent('read', 0), 100);
  assert.equal(barPercent('progress', 25), 25);
  assert.equal(barPercent('progress', 0), 0);
  assert.equal(barPercent('unread', 0), null);
});

test("the bar down a list row's edge fills to the cover bar's figure: full when read, part-way when part-read, empty when unread", () => {
  assert.deepEqual(sideStyle(barPercent('read', 0)), { '--dg-pct': '100%' });
  assert.deepEqual(sideStyle(barPercent('progress', 40)), { '--dg-pct': '40%' });
  assert.deepEqual(sideStyle(barPercent('progress', 0)), { '--dg-pct': '0%' });
  assert.deepEqual(sideStyle(barPercent('unread', 0)), { '--dg-pct': '0%' });
  assert.deepEqual(sideStyle(null), { '--dg-pct': '0%' });
});

test('the count under a card is words: issues for a series, pages for a single, a number for a queued issue', () => {
  assert.equal(countWords(card({ issueCount: 12 })), '12 issues');
  assert.equal(countWords(card({ issueCount: 1 })), '1 issue');
  assert.equal(countWords(card({ formatGroup: 'Singles', pageCount: 24 })), '24 pages');
  assert.equal(countWords(card({ formatGroup: 'Singles', pageCount: null })), null);
  assert.equal(countWords(card({ linkAsIssue: true, number: '4' })), '#4');
});

test('an error from the main process loses Electron\'s wrapping', () => {
  assert.equal(plainProblem(new Error("Error invoking remote method 'getLibrary': Error: The server said no.")), 'The server said no.');
  assert.equal(plainProblem(new Error('Plain words.')), 'Plain words.');
  assert.equal(plainProblem('text'), 'text');
});

test('a Home strip card counts pages for a single and the number for an issue, and reads progress by pages', () => {
  assert.equal(stripCount({ formatGroup: 'Singles', pageCount: 24, number: null }), '24 pages');
  assert.equal(stripCount({ formatGroup: 'Singles', pageCount: null, number: null }), null);
  assert.equal(stripCount({ formatGroup: 'Series', pageCount: 24, number: '4' }), '#4');
  assert.equal(stripCount({ formatGroup: 'Series', pageCount: 24, number: null }), null);
  assert.equal(stripProgress({ pageCount: 40, currentPage: 10 }), 25);
  assert.equal(stripProgress({ pageCount: 40, currentPage: 80 }), 100);
  assert.equal(stripProgress({ pageCount: null, currentPage: 3 }), 0);
});

test('issues sort by number: numbers in order, odd ones next, none last, ties by title', () => {
  assert.equal(numberSortKey('2'), 2);
  assert.equal(numberSortKey('10.5'), 10.5);
  assert.ok(numberSortKey('Annual') > numberSortKey('99999'));
  assert.ok(numberSortKey(null) > numberSortKey('Annual'));
  const cards = [card({ name: 'None', number: null }), card({ name: 'Ten', number: '10' }), card({ name: 'Annual', number: 'Annual' }), card({ name: 'Two', number: '2' }), card({ name: 'Also two', number: '2' })];
  assert.deepEqual(names(organise(cards, SERIES_DEFAULT)), ['Also two', 'Two', 'Ten', 'Annual', 'None']);
  assert.deepEqual(names(organise(cards, { ...SERIES_DEFAULT, desc: true })), ['None', 'Annual', 'Ten', 'Also two', 'Two']);
});

test('an issue works as a card for the bar, with its status and progress', () => {
  const base = {
    id: 5, number: '5', title: null, year: 2020, month: 3, pageCount: 40, summary: null, cover: null, readStatus: 'reading' as const, currentPage: 10,
    missing: false, favourite: true, flagged: false, rating: 3, genres: ['Noir'], format: 'Series', blackAndWhite: true, ageRating: 'Teen',
    writer: 'Wu', publisher: 'X', addedAt: 5,
  };
  const c = issueAsCard(base, 'Neon Harbour');
  assert.equal(c.name, 'Neon Harbour');
  assert.equal(issueAsCard({ ...base, title: 'Low Water' }, 'Neon Harbour').name, 'Low Water');
  assert.equal(readState(c), 'progress');
  assert.equal(progressPercent(c), 25);
  assert.equal(countWords(c), '#5');
  assert.equal(readState(issueAsCard({ ...base, readStatus: 'read' }, 's')), 'read');
  assert.equal(readState(issueAsCard({ ...base, readStatus: 'unread' }, 's')), 'unread');
  assert.deepEqual(names(organise([c], bar({ genre: 'Noir', bw: 'yes', stars: 3, favourites: true }))), ['Neon Harbour']);
  assert.deepEqual(names(organise([c], bar({ format: 'Single' }))), []);
});

test('a "view all" page counts comics like All, and its own filter reads as a chip', () => {
  assert.ok(isFlat({ kind: 'strip', title: 'Sci-Fi Picks', scope: { field: 'genre', value: 'Sci-Fi' } }));
  assert.equal(scopeLabel({ field: 'genre', value: 'Sci-Fi' }), 'Genre: Sci-Fi');
  assert.equal(scopeLabel({ field: 'writer', value: '12', label: 'Alan Moore' }), 'Writer: Alan Moore');
  assert.equal(scopeLabel({ field: 'writer', value: '12' }), 'Writer: #12');
  assert.equal(scopeLabel({ field: 'decade', value: '1990' }), 'Decade: 1990s');
  assert.equal(scopeLabel({ field: 'bw', value: 'yes' }), 'Black & White: Yes');
  assert.equal(scopeLabel({ field: 'reading_queue', value: null }), 'Reading Queue');
});


test('Folder View: the bar works on the comics, and a folder stays unless a flag rules it out', () => {
  const folder = (name: string, over = {}) => ({ name, issueCount: 3, cover: null, hasFavourite: false, hasFlagged: false, yearMin: null, yearMax: null, ...over });
  const folders = [folder('A'), folder('B', { hasFavourite: true }), folder('C', { hasFlagged: true })];
  const files = [card({ name: 'Zed', genres: ['Noir'] }), card({ name: 'Ace', genres: ['Noir'] }), card({ name: 'Mid' })];
  const plain = organiseFolder(folders, files, bar({ sort: 'alpha' }));
  assert.deepEqual(plain.folders.map((f) => f.name), ['A', 'B', 'C']);
  assert.deepEqual(names(plain.files), ['Ace', 'Mid', 'Zed']);
  assert.deepEqual(organiseFolder(folders, files, bar({ genre: 'Noir', sort: 'alpha' })).folders.map((f) => f.name), ['A', 'B', 'C']);
  assert.deepEqual(names(organiseFolder(folders, files, bar({ genre: 'Noir', sort: 'alpha' })).files), ['Ace', 'Zed']);
  assert.deepEqual(organiseFolder(folders, files, bar({ favourites: true })).folders.map((f) => f.name), ['B']);
  assert.deepEqual(organiseFolder(folders, files, bar({ flagged: true })).folders.map((f) => f.name), ['C']);
  // No Group by in Folder View, even if the bar somehow carries one.
  assert.ok(organiseFolder(folders, files, bar({ groupBy: 'genre' })).files.length === 3);
  assert.ok(!FOLDER_SORTS.some((s) => s.value === 'pages'));
  assert.ok(FOLDER_SORTS.some((s) => s.value === 'alpha'));
});

test('Folder View words: years and issue counts under a folder, and the item count above', () => {
  const f = { name: 'x', issueCount: 12, cover: null, hasFavourite: false, hasFlagged: false, yearMin: 1980 as number | null, yearMax: 1993 as number | null };
  assert.equal(folderCountWords(f), '1980–1993 · 12 issues');
  assert.equal(folderCountWords({ ...f, issueCount: 1, yearMax: 1980 }), '1980 · 1 issue');
  assert.equal(folderCountWords({ ...f, yearMin: null, yearMax: null, issueCount: 3 }), '3 issues');
  assert.equal(folderCountWords({ ...f, yearMax: null }), '1980 · 12 issues');
  assert.equal(itemCount(2, 4), '6 Items');
  assert.equal(itemCount(0, 1), '1 Item');
  assert.equal(itemCount(0, 0), '0 Items');
});

test('a comic in Folder View is named for its series; in a search it says where it lives', () => {
  const file = { id: 5, number: '12', title: 'Low Water', year: 1978, month: null, pageCount: 32, summary: null, cover: null, readStatus: 'reading' as const, currentPage: 4,
    missing: false, favourite: false, flagged: false, rating: null, genres: [], format: null, blackAndWhite: false, ageRating: null, writer: null, publisher: null, addedAt: 1,
    series: 'Prog 12', folder: 'Judge Dredd/1980s', searchRank: 1 };
  assert.equal(folderFileAsCard(file).searchRank, 1);
  assert.equal(folderFileAsCard(file).name, 'Prog 12');
  assert.equal(folderFileAsCard(file).where, undefined);
  assert.equal(folderFileAsCard(file, '2000 AD').where, '2000 AD › Judge Dredd › 1980s');
  assert.equal(folderFileAsCard({ ...file, folder: '' }, '2000 AD').where, '2000 AD');
  assert.equal(folderFileAsCard({ ...file, series: '' }).name, 'Low Water');
  assert.equal(folderFileAsCard({ ...file, series: '', title: null }).name, '#12');
});

test('a folder strip\'s "view all" reads as a chip with the folder\'s own name', () => {
  assert.equal(scopeLabel({ field: 'folder', value: 'D:/Comics/Indie' }), 'Folder: Indie');
  assert.equal(scopeLabel({ field: 'folder', value: 'D:\\Comics\\Indie' }), 'Folder: Indie');
});

test('a series row says how many of its issues are read', () => {
  const figure = (over: Partial<LibraryCard>) => rowFigure(card({ formatGroup: 'Series', ...over }));
  assert.deepEqual(figure({ issueCount: 2500, readCount: 60 }), { text: '60 of 2500', label: '60 of 2500 issues read' });
  // Unread and finished series show it too.
  assert.equal(figure({ issueCount: 5, readCount: 0 })?.text, '0 of 5');
  assert.equal(figure({ issueCount: 6, readCount: 6 })?.text, '6 of 6');
  assert.equal(figure({ issueCount: 1, readCount: 0 })?.label, '0 of 1 issue read');
  assert.equal(figure({ issueCount: 0 }), null);
});

test('a single issue row shows its percentage, only while part-read', () => {
  const single = (over: Partial<LibraryCard>) => rowFigure(card({ formatGroup: 'Singles', pageCount: 100, ...over }));
  assert.deepEqual(single({ currentPage: 43, readingCount: 1 }), { text: '43%', label: '43% read' });
  assert.equal(single({}), null);
  assert.equal(single({ currentPage: 0, readCount: 1 }), null);
  // One issue of a series (a queue card, a search result) is a single issue too.
  assert.equal(rowFigure(card({ formatGroup: 'Series', linkAsIssue: true, pageCount: 20, currentPage: 5, readingCount: 1 }))?.text, '25%');
});

test('a part-read series keeps the bar down the side of its row', () => {
  const series = card({ formatGroup: 'Series', issueCount: 2500, readCount: 60, seriesPercent: 2 });
  assert.deepEqual(sideStyle(barPercent(readState(series), progressPercent(series))), { '--dg-pct': '2%' });
});

test('search results list name matches first, and the chosen sort applies within each rank', () => {
  const cards = [
    card({ name: 'Alpha', searchRank: 2 }),
    card({ name: 'Beta', searchRank: 1 }),
    card({ name: 'Zulu', searchRank: 0 }),
    card({ name: 'Moorelands', searchRank: 0 }),
  ];
  assert.deepEqual(names(organise(cards, bar())), ['Moorelands', 'Zulu', 'Beta', 'Alpha']);
  assert.deepEqual(names(organise(cards, bar({ desc: true }))), ['Zulu', 'Moorelands', 'Beta', 'Alpha']);
});

// 2000 AD (2026-12-18): 2,484 of its 2,500 issues have no month, and #2499 and #2500 sorted below an older dated one.
test('a series sorted Newest: undated issues take the month before them, and same-month issues go by number', () => {
  const dated: Record<number, number> = { 2468: 2, 2469: 2, 2485: 6, 2486: 6, 2487: 6, 2488: 6, 2489: 7, 2494: 8, 2497: 8, 2498: 9 };
  const issues = [];
  for (let n = 2464; n <= 2500; n++) issues.push({ id: n, number: String(n), year: 2026, month: dated[n] ?? null });
  const months = inferMonths(issues);
  assert.equal(months.get(2499), 9);
  assert.equal(months.get(2500), 9);
  assert.equal(months.get(2475), 2);
  assert.equal(months.get(2464), 0);
  const cards = issues.map((i) => card({ id: i.id, name: '2000 AD', number: i.number, latestYear: i.year, latestMonth: months.get(i.id) ?? null }));
  const numbers = (cs: LibraryCard[]) => cs.map((c) => c.number);
  assert.deepEqual(numbers(organise(cards, bar({ sort: 'newest', desc: true }), { tieByNumber: true })).slice(0, 5), ['2500', '2499', '2498', '2497', '2496']);
  assert.deepEqual(numbers(organise(cards, bar({ sort: 'newest' }), { tieByNumber: true })).slice(0, 3), ['2464', '2465', '2466']);
});

test('inferMonths takes nothing from another year and leaves an unnumbered issue its own month', () => {
  const months = inferMonths([
    { id: 1, number: '1', year: 2025, month: 11 },
    { id: 2, number: '2', year: 2026, month: null },
    { id: 3, number: 'Annual', year: 2026, month: null },
    { id: 4, number: null, year: 2026, month: 5 },
  ]);
  assert.deepEqual([1, 2, 3, 4].map((id) => months.get(id)), [11, 0, 0, 5]);
});

test('without the option, ties still go A–Z, as in the library lists', () => {
  const a = card({ name: 'Zed', number: '1', latestYear: 2020, latestMonth: 3 });
  const b = card({ name: 'Ace', number: '2', latestYear: 2020, latestMonth: 3 });
  assert.deepEqual(names(organise([a, b], bar({ sort: 'newest' }))), ['Ace', 'Zed']);
});
