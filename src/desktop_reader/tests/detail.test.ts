// The Series and Issue screens' data and what they change on the server (v2.12 Item 4, step 4).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { fetchIssueDetail, fetchSeries, parseIssueDetail, parseSeries, toSeriesIssue } from '../src/main/server/detail.ts';
import * as actions from '../src/main/server/actions.ts';

async function serve(handler: (method: string, url: string, body: string) => [number, unknown]) {
  const calls: string[] = [];
  const server = createServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => (body += chunk));
    req.on('end', () => {
      calls.push(`${req.method} ${req.url}${body ? ` ${body}` : ''}`);
      const [code, json] = handler(req.method ?? 'GET', req.url ?? '', body);
      res.writeHead(code, { 'Content-Type': 'application/json' }).end(JSON.stringify(json));
    });
  });
  await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
  const address = `http://127.0.0.1:${(server.address() as { port: number }).port}`;
  return { address, calls, close: () => server.close() };
}

test('a series issue is read field by field', () => {
  const issue = toSeriesIssue({
    id: 3, number: '3', title: 'Low Water', year: 2019, month: 5, page_count: 30, summary: 'A tide.', cover_path: '/api/cover/3?v=20260101000000',
    read_status: 'reading', current_page: 9, missing: false, favorites: true, flagged_for_review: true, personal_rating: 4, genres: ['Noir', 5],
    format: 'Series', black_and_white: true, age_rating: '12+', writer: 'Maya Okafor', publisher: 'Tidewater', date_added: '2026-01-02T00:00:00Z',
  });
  assert.deepEqual(issue, {
    id: 3, number: '3', title: 'Low Water', year: 2019, month: 5, pageCount: 30, summary: 'A tide.', cover: 'dgb-server://cover/3/20260101000000',
    readStatus: 'reading', currentPage: 9, missing: false, favourite: true, flagged: true, rating: 4, genres: ['Noir'], format: 'Series',
    blackAndWhite: true, ageRating: '12+', writer: 'Maya Okafor', publisher: 'Tidewater', addedAt: Date.parse('2026-01-02T00:00:00Z'),
  });
  assert.equal(toSeriesIssue({ id: 0 }), null);
  assert.equal(toSeriesIssue('x'), null);
  const bare = toSeriesIssue({ id: 1, read_status: 'strange', personal_rating: 8, current_page: -2 });
  assert.equal(bare?.readStatus, 'unread');
  assert.equal(bare?.rating, null);
  assert.equal(bare?.currentPage, 0);
  assert.equal(bare?.missing, false);
});

test('a series keeps its issues and drops unusable ones', () => {
  const series = parseSeries({ series: 'Neon Harbour', publisher: 'Tidewater', year: 2019, format_group: 'Series', cover_path: '/api/cover/1', genres: ['Sci-Fi'], issues: [{ id: 1 }, { nope: 1 }, { id: 2 }] });
  assert.equal(series?.name, 'Neon Harbour');
  assert.deepEqual(series?.issues.map((i) => i.id), [1, 2]);
  assert.equal(series?.cover, 'dgb-server://cover/1');
  assert.equal(parseSeries({ series: 'X' }), null);
  assert.equal(parseSeries({ issues: [] }), null);
});

test('an issue page reads credits from the people lists, falling back to the plain text', () => {
  const full = parseIssueDetail({
    id: 3, series: 'Neon Harbour', number: '3', title: 'Low Water', year: 2019, publisher: 'Tidewater', language: 'English', format: 'Series', format_group: 'Series',
    summary: 'S', writers: [{ person_id: 1, name: 'Maya Okafor' }, { person_id: 2, name: 'Pat' }], pencillers: [], penciller: 'Tomas Reyes', writer: 'ignored',
    genres: ['Noir'], age_rating: '12+', page_count: 30, cover_path: '/api/cover/3', read_status: 'read', current_page: 0, favorites: true,
    personal_rating: 3, missing: false, flagged_for_review: true, prev_issue_id: 2, next_issue_id: null,
  });
  // Each name keeps the server's id for the person, which its link needs; a plain-text credit has none.
  assert.deepEqual(full?.writers, [{ id: 1, name: 'Maya Okafor' }, { id: 2, name: 'Pat' }]);
  assert.deepEqual(full?.pencillers, [{ id: null, name: 'Tomas Reyes' }]);
  assert.equal(full?.prevIssueId, 2);
  assert.equal(full?.nextIssueId, null);
  assert.equal(full?.readStatus, 'read');
  assert.equal(full?.flagged, true);
  assert.equal(parseIssueDetail({ id: 1 }), null);
  assert.equal(parseIssueDetail({ series: 'X' }), null);
  assert.deepEqual(parseIssueDetail({ id: 1, series: 'X', writer: 'Solo' })?.writers, [{ id: null, name: 'Solo' }]);
  assert.equal(parseIssueDetail({ id: 1, series: 'X', count: 4 })?.count, 4);
  assert.equal(parseIssueDetail({ id: 1, series: 'X' })?.count, null);
  assert.equal(parseIssueDetail({ id: 1, series: 'X', queued_for_reading: true })?.queued, true);
  assert.equal(parseIssueDetail({ id: 1, series: 'X' })?.queued, false);
});

test('series and issue are fetched, and a missing one says so', async () => {
  const fake = await serve((_m, url) => {
    if (url === '/api/series/7') return [200, { series: 'S', issues: [{ id: 7 }] }];
    if (url === '/api/issue/7') return [200, { id: 7, series: 'S' }];
    return [404, { detail: 'no' }];
  });
  try {
    assert.equal((await fetchSeries(fake.address, 7)).issues.length, 1);
    assert.equal((await fetchIssueDetail(fake.address, 7)).id, 7);
    await assert.rejects(fetchSeries(fake.address, 8), /series/);
    await assert.rejects(fetchIssueDetail(fake.address, 8), /comic/);
  } finally {
    fake.close();
  }
});

test('read, favourite, rating and the queue go to the routes the web and mobile apps use', async () => {
  const fake = await serve(() => [200, {}]);
  try {
    await actions.markRead(fake.address, [5], true);
    await actions.markRead(fake.address, [5], false);
    await actions.markRead(fake.address, [1, 2, 3], true);
    await actions.markRead(fake.address, [1, 2], false);
    await actions.markRead(fake.address, [], true);
    await actions.setFavourite(fake.address, 9, true);
    await actions.setFavourite(fake.address, 9, false);
    await actions.setRating(fake.address, 9, 4);
    await actions.setRating(fake.address, 9, 0);
    await actions.setQueued(fake.address, 9, true);
    await actions.setQueued(fake.address, 9, false);
    assert.deepEqual(fake.calls, [
      'POST /api/progress/5/mark-read',
      'POST /api/progress/5/mark-unread',
      'POST /api/progress/bulk/mark-read {"issue_ids":[1,2,3]}',
      'POST /api/progress/bulk/mark-unread {"issue_ids":[1,2]}',
      'POST /api/progress/bulk/favorite {"issue_ids":[9]}',
      'POST /api/progress/bulk/unfavorite {"issue_ids":[9]}',
      'POST /api/progress/bulk/rate {"issue_ids":[9],"rating":4}',
      'POST /api/progress/bulk/rate {"issue_ids":[9],"rating":0}',
      'POST /api/progress/bulk/queue-reading {"issue_ids":[9]}',
      'POST /api/progress/bulk/unqueue-reading {"issue_ids":[9]}',
    ]);
  } finally {
    fake.close();
  }
});

test('a refused change is told, not hidden', async () => {
  const fake = await serve(() => [500, {}]);
  try {
    await assert.rejects(actions.setRating(fake.address, 9, 3), /500/);
    await assert.rejects(actions.markRead(fake.address, [1], true), /500/);
  } finally {
    fake.close();
  }
});

test('a series opened from a "view all" page asks only for the matching issues', async () => {
  const fake = await serve(() => [200, { series: 'S', issues: [{ id: 7 }] }]);
  try {
    await fetchSeries(fake.address, 7, { field: 'genre', value: 'Sci-Fi' });
    await fetchSeries(fake.address, 7, { field: 'reading_queue', value: null });
    await fetchSeries(fake.address, 7);
    assert.deepEqual(fake.calls, ['GET /api/series/7?field=genre&value=Sci-Fi', 'GET /api/series/7?field=reading_queue', 'GET /api/series/7']);
  } finally {
    fake.close();
  }
});

