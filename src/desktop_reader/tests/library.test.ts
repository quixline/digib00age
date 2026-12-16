// The library as cards, and its covers (v2.12 Item 4, step 2).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import type { Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { parseCoverUrl, parseServerUrl, serverPageResponse } from '../src/main/pages/protocols.ts';
import { ServerPages } from '../src/main/pages/server-pages.ts';
import { coverAddress, fetchLibrary, fieldQuery, parseFieldScope, parseLibrary, parseScope, toCard } from '../src/main/server/library.ts';

const SERIES = {
  series: 'Neon Harbour',
  title: 'ignored',
  issue_count: 12,
  unread_count: 9,
  read_count: 2,
  reading_count: 1,
  progress_percent: 21,
  cover_path: '/api/cover/42?v=20261201101500',
  publisher: 'Tidewater Press',
  year: 2019,
  format_group: 'Series',
  page_count: 24,
  current_page: 3,
  summary: 'A salvage diver finds a signal.',
  genres: ['Sci-Fi', 'Noir'],
  writers: ['Maya Okafor'],
  formats: ['Trade Paperback'],
  age_ratings: ['Teen'],
  has_bw: false,
  series_anchor_id: 42,
  favorites: true,
  flagged_for_review: false,
  personal_rating: 4,
  match_unread: false,
  match_reading: true,
  match_read: false,
  date_added: '2026-11-02T10:00:00',
  latest_year: 2023,
  latest_month: 5,
};

test('a card is read from the server\'s words, field by field', () => {
  assert.deepEqual(toCard(SERIES), {
    id: 42,
    name: 'Neon Harbour',
    publisher: 'Tidewater Press',
    year: 2019,
    genres: ['Sci-Fi', 'Noir'],
    formats: ['Trade Paperback'],
    ageRatings: ['Teen'],
    writers: ['Maya Okafor'],
    hasBw: false,
    issueCount: 12,
    unreadCount: 9,
    readCount: 2,
    readingCount: 1,
    seriesPercent: 21,
    matchUnread: false,
    matchReading: true,
    matchRead: false,
    favourite: true,
    flagged: false,
    rating: 4,
    cover: 'dgb-server://cover/42/20261201101500',
    formatGroup: 'Series',
    summary: 'A salvage diver finds a signal.',
    pageCount: 24,
    currentPage: 3,
    linkAsIssue: false,
    number: null,
    latestYear: 2023,
    latestMonth: 5,
    addedAt: Date.parse('2026-11-02T10:00:00'),
    searchRank: null,
  });
});

test('a card without an id or a name is dropped, and a missing field takes its quiet default', () => {
  assert.equal(toCard(null), null);
  assert.equal(toCard('card'), null);
  assert.equal(toCard({ series: 'No id' }), null);
  assert.equal(toCard({ series_anchor_id: 1, series: '  ' }), null);
  assert.equal(toCard({ series_anchor_id: 0, series: 'Zero' }), null);
  const bare = toCard({ series_anchor_id: 7, series: 'Bare', issue_count: 3, unread_count: 3 })!;
  assert.equal(bare.cover, null);
  assert.deepEqual(bare.genres, []);
  assert.equal(bare.formatGroup, 'Series');
  assert.equal(bare.favourite, false);
  assert.equal(bare.rating, null);
  assert.equal(bare.addedAt, 0);
  assert.equal(bare.latestYear, null);
});

test('a server that predates the status flags is read as the mobile app reads it', () => {
  const old = toCard({ series_anchor_id: 1, series: 'Old', issue_count: 4, unread_count: 4, read_count: 0, reading_count: 0 })!;
  assert.deepEqual([old.matchUnread, old.matchReading, old.matchRead], [true, false, false]);
  const part = toCard({ series_anchor_id: 1, series: 'Part', issue_count: 4, unread_count: 2, read_count: 1, reading_count: 1 })!;
  assert.deepEqual([part.matchUnread, part.matchReading, part.matchRead], [false, true, true]);
});

test('a rating outside one to five, and a latest date missing from the card, are handled', () => {
  assert.equal(toCard({ ...SERIES, personal_rating: 0 })!.rating, null);
  assert.equal(toCard({ ...SERIES, personal_rating: 6 })!.rating, null);
  const issueLike = toCard({ ...SERIES, latest_year: undefined, latest_month: undefined, year: 2001, month: 6 })!;
  assert.deepEqual([issueLike.latestYear, issueLike.latestMonth], [2001, 6]);
  assert.equal(toCard({ ...SERIES, date_added: 'not a date' })!.addedAt, 0);
});

test('only a cover path the server really uses becomes a cover address', () => {
  assert.equal(coverAddress('/api/cover/42'), 'dgb-server://cover/42');
  assert.equal(coverAddress('/api/cover/42?v=2026'), 'dgb-server://cover/42/2026');
  for (const bad of ['/api/cover/x', '/api/cover/42?v=a/b', '/api/cover/42?w=1', 'http://elsewhere/api/cover/42', '/api/page/1/2', '', null, 5]) {
    assert.equal(coverAddress(bad), null, String(bad));
  }
});

test('a library answer is a list of cards, and anything else is not an answer', () => {
  assert.deepEqual(parseLibrary([]), []);
  assert.equal(parseLibrary([SERIES, { nonsense: true }, null])!.length, 1);
  for (const bad of [null, {}, 'x', 5]) assert.equal(parseLibrary(bad), null);
});

test('the window can only ask for all of the library or one tab by its number', () => {
  assert.deepEqual(parseScope({ tabId: null }), { tabId: null });
  assert.deepEqual(parseScope({ tabId: 3 }), { tabId: 3 });
  for (const bad of [null, undefined, 3, {}, { tabId: 0 }, { tabId: -1 }, { tabId: 1.5 }, { tabId: '3' }, []]) {
    assert.equal(parseScope(bad), null, JSON.stringify(bad));
  }
});

async function libraryServer() {
  const asked: string[] = [];
  let covers = 0;
  const server: Server = createServer((request, response) => {
    asked.push(request.url!);
    if (request.url === '/api/library') response.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify([SERIES]));
    else if (request.url === '/api/library?tab_id=3') response.writeHead(200, { 'Content-Type': 'application/json' }).end('[]');
    else if (request.url === '/api/library?tab_id=9') response.writeHead(404).end();
    else if (request.url?.startsWith('/api/cover/42')) {
      covers++;
      response.writeHead(200, { 'Content-Type': 'image/jpeg' }).end('cover-bytes');
    } else if (request.url === '/api/cover/43') response.writeHead(200, { 'Content-Type': 'text/html' }).end('<html>');
    else response.writeHead(404).end();
  });
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  return {
    origin: `http://127.0.0.1:${(server.address() as AddressInfo).port}`,
    asked,
    covers: () => covers,
    close: () => new Promise<void>((resolve) => (server.closeAllConnections(), server.close(() => resolve()))),
  };
}

test('the whole library, or one tab\'s, is asked for; a tab that is gone says so', async (t) => {
  const fake = await libraryServer();
  t.after(() => fake.close());
  assert.equal((await fetchLibrary(fake.origin, { tabId: null }))[0].name, 'Neon Harbour');
  assert.deepEqual(await fetchLibrary(fake.origin, { tabId: 3 }), []);
  await assert.rejects(() => fetchLibrary(fake.origin, { tabId: 9 }), /no longer on the server/);
  assert.deepEqual(fake.asked, ['/api/library', '/api/library?tab_id=3', '/api/library?tab_id=9']);
});

test('a cover address is told apart from a page address', () => {
  assert.deepEqual(parseCoverUrl('dgb-server://cover/42/2026'), { issue: 42, version: '2026' });
  assert.deepEqual(parseCoverUrl('dgb-server://cover/42'), { issue: 42, version: null });
  for (const bad of ['dgb-server://cover', 'dgb-server://cover/x', 'dgb-server://cover/42/a/b', 'dgb-server://cover/42/a b', 'dgb-server://cover/42?v=1', 'dgb-server://page/1/2', 'dgb-local://cover/42']) {
    assert.equal(parseCoverUrl(bad), null, bad);
  }
  assert.equal(parseServerUrl('dgb-server://cover/42/2026'), null);
});

test('a cover is fetched once and kept, a changed version is a new cover, and trouble is a status', async (t) => {
  const fake = await libraryServer();
  t.after(() => fake.close());
  const pages = new ServerPages({ getServer: () => fake.origin });
  const get = (url: string) => serverPageResponse({ url, method: 'GET' }, pages);
  const first = await get('dgb-server://cover/42/20261201101500');
  assert.equal(first.status, 200);
  assert.equal(first.headers.get('content-type'), 'image/jpeg');
  assert.equal(await first.text(), 'cover-bytes');
  await get('dgb-server://cover/42/20261201101500');
  assert.equal(fake.covers(), 1);
  await get('dgb-server://cover/42/20261202000000');
  assert.equal(fake.covers(), 2);
  assert.ok(fake.asked.includes('/api/cover/42?v=20261201101500'));
  assert.equal((await get('dgb-server://cover/99')).status, 404);
  assert.equal((await get('dgb-server://cover/43')).status, 502); // not a picture
  assert.equal((await serverPageResponse({ url: 'dgb-server://cover/42', method: 'POST' }, pages)).status, 405);
  const none = new ServerPages({ getServer: () => null });
  assert.equal((await serverPageResponse({ url: 'dgb-server://cover/42', method: 'GET' }, none)).status, 404);
  const down = new ServerPages({ getServer: () => 'http://127.0.0.1:1' });
  assert.equal((await serverPageResponse({ url: 'dgb-server://cover/42', method: 'GET' }, down)).status, 502);
});

// --- Home strips and search (v2.12 Item 4, step 3) ---
import { parseStrips, toHomeCard, fetchHomeStrips } from '../src/main/server/home.ts';

test('a search asks the server for matching titles, and a tab is searched there too', async () => {
  const seen: string[] = [];
  const server = createServer((req, res) => {
    seen.push(req.url ?? '');
    res.writeHead(200, { 'Content-Type': 'application/json' }).end('[]');
  });
  await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
  const address = `http://127.0.0.1:${(server.address() as { port: number }).port}`;
  try {
    await fetchLibrary(address, { tabId: null, query: 'neon harbour & co' });
    assert.deepEqual(seen, ['/api/library?q=neon%20harbour%20%26%20co']);
  } finally {
    server.close();
  }
  assert.deepEqual(parseScope({ tabId: null, query: '  neon ' }), { tabId: null, query: 'neon' });
  assert.equal(parseScope({ tabId: null, query: '   ' }), null);
  assert.equal(parseScope({ tabId: null, query: 'x'.repeat(201) }), null);
  assert.equal(parseScope({ tabId: null, query: 5 }), null);
  // A search narrows a Libraries tab or a "view all" page too; the server does both.
  assert.deepEqual(parseScope({ tabId: 2, query: ' neon ' }), { tabId: 2, query: 'neon' });
  assert.deepEqual(parseScope({ tabId: null, field: { field: 'genre', value: 'Noir' }, query: 'x' }), { tabId: null, field: { field: 'genre', value: 'Noir', label: null }, query: 'x' });
  assert.equal(parseScope({ tabId: 2, query: '  ' }), null);
  assert.deepEqual(parseScope({ tabId: null }), { tabId: null });
});

test('a Home card is read field by field', () => {
  const card = toHomeCard({
    id: 7, series: 'Saltmarsh', number: '2', year: 2018, format_group: 'Series', cover_path: '/api/cover/7?v=20260101000000',
    read_status: 'reading', page_count: 24, current_page: 9, genres: ['Noir', 3], favorites: true, personal_rating: 4, flagged_for_review: true,
  });
  assert.deepEqual(card, {
    id: 7, name: 'Saltmarsh', number: '2', year: 2018, genres: ['Noir'], formatGroup: 'Series', cover: 'dgb-server://cover/7/20260101000000',
    readStatus: 'reading', pageCount: 24, currentPage: 9, favourite: true, flagged: true, rating: 4,
  });
  const bare = toHomeCard({ id: 1, series: 'X' });
  assert.equal(bare?.readStatus, 'unread');
  assert.equal(bare?.cover, null);
  assert.equal(bare?.flagged, false);
  assert.equal(toHomeCard({ id: 0, series: 'X' }), null);
  assert.equal(toHomeCard({ id: 1, series: '  ' }), null);
  assert.equal(toHomeCard('x'), null);
  assert.equal(toHomeCard({ id: 1, series: 'X', read_status: 'weird', personal_rating: 9 })?.rating, null);
});

test('Home strips keep their order and drop empty ones', () => {
  const strips = parseStrips({ strips: [
    { id: 1, title: 'Continue Reading', items: [] },
    { id: 2, title: 'Recently Added', items: [{ id: 5, series: 'A' }, { nonsense: true }, { id: 6, series: 'B' }] },
    { id: 3, title: 'Noir', items: [{ id: 9, series: 'C' }] },
    { title: 'No id', items: [{ id: 1, series: 'D' }] },
  ] });
  assert.deepEqual(strips?.map((s) => [s.title, s.items.map((c) => c.name)]), [['Recently Added', ['A', 'B']], ['Noir', ['C']]]);
  assert.equal(parseStrips({ strips: 'x' }), null);
  assert.equal(parseStrips([]), null);
});

test('fetchHomeStrips reads the strips and explains a missing page', async () => {
  const server = createServer((req, res) => {
    if (req.url === '/api/home/strips') res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify({ strips: [{ id: 1, title: 'T', items: [{ id: 2, series: 'S' }] }] }));
    else res.writeHead(404).end();
  });
  await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
  const address = `http://127.0.0.1:${(server.address() as { port: number }).port}`;
  try {
    assert.equal((await fetchHomeStrips(address)).length, 1);
  } finally {
    server.close();
  }
  const gone = createServer((_req, res) => res.writeHead(404).end());
  await new Promise<void>((done) => gone.listen(0, '127.0.0.1', done));
  try {
    await assert.rejects(fetchHomeStrips(`http://127.0.0.1:${(gone.address() as { port: number }).port}`), /Home page/);
  } finally {
    gone.close();
  }
});

test('a "view all" scope is only a field the server knows with a value it can use', () => {
  assert.deepEqual(parseFieldScope('genre', 'Sci-Fi'), { field: 'genre', value: 'Sci-Fi', label: null });
  assert.deepEqual(parseFieldScope('writer', '12', 'Alan Moore'), { field: 'writer', value: '12', label: 'Alan Moore' });
  assert.deepEqual(parseFieldScope('reading_queue', 'ignored'), { field: 'reading_queue', value: null, label: null });
  assert.deepEqual(parseFieldScope('bw', 'yes'), { field: 'bw', value: 'yes', label: null });
  // The server turns a writer, artist or decade into a number and would fail on anything else.
  for (const [field, value] of [['writer', 'Alan'], ['artist', '1.5'], ['decade', '90s'], ['bw', 'maybe'], ['genre', ''], ['genre', 5], ['title', 'x'], [5, 'x'], ['genre', 'x'.repeat(201)]]) {
    assert.equal(parseFieldScope(field, value), null, `${field}=${value}`);
  }
  assert.equal(fieldQuery({ field: 'genre', value: 'Sci-Fi & Noir' }), 'field=genre&value=Sci-Fi%20%26%20Noir');
  assert.equal(fieldQuery({ field: 'reading_queue', value: null }), 'field=reading_queue');
});

test('a folder strip\'s "view all" is asked for by folder path, not by field', () => {
  assert.deepEqual(parseFieldScope('folder', 'D:/Indie/Noir'), { field: 'folder', value: 'D:/Indie/Noir', label: null });
  for (const value of ['', null, 5, 'x'.repeat(1001), 'a\0b']) assert.equal(parseFieldScope('folder', value), null, String(value));
  assert.equal(fieldQuery({ field: 'folder', value: 'D:/Indie & Co/Noir' }), 'folder_path=D%3A%2FIndie%20%26%20Co%2FNoir');
  assert.deepEqual(parseScope({ tabId: null, field: { field: 'folder', value: 'D:/Indie' } }), { tabId: null, field: { field: 'folder', value: 'D:/Indie', label: null } });
});

test('the window may ask for one field\'s value, but not with a tab or a search', () => {
  assert.deepEqual(parseScope({ tabId: null, field: { field: 'genre', value: 'Noir' } }), { tabId: null, field: { field: 'genre', value: 'Noir', label: null } });
  assert.equal(parseScope({ tabId: 3, field: { field: 'genre', value: 'Noir' } }), null);
  assert.equal(parseScope({ tabId: null, field: { field: 'writer', value: 'Alan' } }), null);
  assert.equal(parseScope({ tabId: null, field: 'genre' }), null);
});

test('a field\'s value is asked of the server as field and value', async () => {
  const seen: string[] = [];
  const server = createServer((req, res) => {
    seen.push(req.url ?? '');
    res.writeHead(200, { 'Content-Type': 'application/json' }).end('[]');
  });
  await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
  const address = `http://127.0.0.1:${(server.address() as { port: number }).port}`;
  try {
    await fetchLibrary(address, { tabId: null, field: { field: 'genre', value: 'Sci-Fi' } });
    await fetchLibrary(address, { tabId: null, field: { field: 'reading_queue', value: null } });
    assert.deepEqual(seen, ['/api/library?field=genre&value=Sci-Fi', '/api/library?field=reading_queue']);
  } finally {
    server.close();
  }
});

test('a strip the admin added from a field can be opened in full, and so can a folder strip; the others cannot', () => {
  const card = [{ id: 5, series: 'A' }];
  const strips = parseStrips({ strips: [
    { id: 1, title: 'Recently Added', items: card, basis_type: 'builtin' },
    { id: 2, title: 'Sci-Fi Picks', items: card, basis_type: 'field', field_name: 'genre', field_value: 'Sci-Fi', field_value_label: null },
    { id: 3, title: 'Alan Moore', items: card, basis_type: 'field', field_name: 'writer', field_value: '12', field_value_label: 'Alan Moore' },
    { id: 4, title: 'Queue', items: card, basis_type: 'field', field_name: 'reading_queue', field_value: null },
    { id: 5, title: 'Indie', items: card, basis_type: 'folder', folder_path: 'D:/Indie' },
    { id: 6, title: 'Odd', items: card, basis_type: 'field', field_name: 'writer', field_value: 'Alan' },
    { id: 7, title: 'Old server', items: card },
  ] });
  assert.deepEqual(strips?.map((s) => [s.title, s.scope]), [
    ['Recently Added', null],
    ['Sci-Fi Picks', { field: 'genre', value: 'Sci-Fi', label: null }],
    ['Alan Moore', { field: 'writer', value: '12', label: 'Alan Moore' }],
    ['Queue', { field: 'reading_queue', value: null, label: null }],
    ['Indie', { field: 'folder', value: 'D:/Indie', label: null }],
    ['Odd', null],
    ['Old server', null],
  ]);
});


test('a search result says how good its match is, and nothing without one', () => {
  assert.equal(toCard({ ...SERIES, search_rank: 0 })!.searchRank, 0);
  assert.equal(toCard({ ...SERIES, search_rank: 2 })!.searchRank, 2);
  assert.equal(toCard({ ...SERIES, search_rank: null })!.searchRank, null);
});

test('a search of a tab or a "view all" page asks the server for both together', async () => {
  const asked: string[] = [];
  const server = createServer((request, response) => {
    asked.push(request.url!);
    response.writeHead(200, { 'Content-Type': 'application/json' }).end('[]');
  });
  await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
  const address = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  try {
    await fetchLibrary(address, { tabId: 3, query: 'a & b' });
    await fetchLibrary(address, { tabId: null, field: { field: 'genre', value: 'Noir' }, query: 'moore' });
    await fetchLibrary(address, { tabId: null, field: { field: 'folder', value: 'D:/Comics' }, query: 'moore' });
    assert.deepEqual(asked, [
      '/api/library?tab_id=3&q=a%20%26%20b',
      '/api/library?field=genre&value=Noir&q=moore',
      '/api/library?folder_path=D%3A%2FComics&q=moore',
    ]);
  } finally {
    server.close();
  }
});
