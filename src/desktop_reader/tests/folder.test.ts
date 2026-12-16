// Folder View's data (v2.12 Item 4, step 5): one level of a folder library, its search, and what the window may ask for.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { fetchFolder, fetchFolderSearch, folderOf, parseFolder, parseFolderPath, parseFolderQuery, parseFolderSearch, toFolderEntry, toFolderFile } from '../src/main/server/folder.ts';

async function serve(handler: (url: string) => [number, unknown]) {
  const calls: string[] = [];
  const server = createServer((req, res) => {
    calls.push(req.url ?? '');
    const [code, json] = handler(req.url ?? '');
    res.writeHead(code, { 'Content-Type': 'application/json' }).end(JSON.stringify(json));
  });
  await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
  return { address: `http://127.0.0.1:${(server.address() as { port: number }).port}`, calls, close: () => server.close() };
}

const FOLDER = { name: 'Judge Dredd', issue_count: 120, cover_path: '/api/cover/9?v=20260101000000', has_favorite: true, has_flagged_review: false, year_min: 1980, year_max: 1993 };
const FILE = { id: 5, series: 'Prog 12', number: '12', title: null, year: 1978, page_count: 32, cover_path: '/api/cover/5', read_status: 'reading', current_page: 4, format: 'Weekly' };

test('a folder is read from the server\'s words, field by field', () => {
  assert.deepEqual(toFolderEntry(FOLDER), {
    name: 'Judge Dredd', issueCount: 120, cover: 'dgb-server://cover/9/20260101000000', hasFavourite: true, hasFlagged: false, yearMin: 1980, yearMax: 1993,
  });
  const bare = toFolderEntry({ name: 'Empty' });
  assert.deepEqual(bare, { name: 'Empty', issueCount: 0, cover: null, hasFavourite: false, hasFlagged: false, yearMin: null, yearMax: null });
  for (const bad of [null, 'x', {}, { name: '  ' }, { name: 5 }]) assert.equal(toFolderEntry(bad), null);
});

test('a comic in Folder View has its series and its folder', () => {
  const file = toFolderFile({ ...FILE, relative_folder: 'Judge Dredd\\1980s' });
  assert.equal(file?.series, 'Prog 12');
  assert.equal(file?.folder, 'Judge Dredd/1980s');
  assert.equal(file?.readStatus, 'reading');
  assert.equal(toFolderFile(FILE)?.folder, '');
  assert.equal(toFolderFile({ ...FILE, search_rank: 2 })?.searchRank, 2);
  assert.equal(toFolderFile(FILE)?.searchRank, null);
  assert.equal(toFolderFile({ series: 'No id' }), null);
  assert.equal(toFolderFile({ id: 1 })?.series, '');
});

test('a search result says where it lives, whichever way the server writes the separator', () => {
  assert.equal(folderOf('.'), '');
  assert.equal(folderOf('A/B'), 'A/B');
  assert.equal(folderOf('A\\B\\C'), 'A/B/C');
  assert.equal(folderOf(undefined), '');
  assert.equal(folderOf(5), '');
});

test('a folder level and a search are lists, and one bad entry never stops the rest', () => {
  const level = parseFolder({ tab_id: 3, path: '', folders: [FOLDER, { nonsense: true }, { name: 'Specials' }], files: [FILE, null, { id: 6, series: 'Prog 13' }] });
  assert.deepEqual(level?.folders.map((f) => f.name), ['Judge Dredd', 'Specials']);
  assert.deepEqual(level?.files.map((f) => f.id), [5, 6]);
  assert.equal(parseFolder({ folders: [] }), null);
  assert.equal(parseFolder({ files: [] }), null);
  assert.equal(parseFolder([]), null);
  assert.deepEqual(parseFolderSearch({ results: [FILE, 3] })?.map((f) => f.id), [5]);
  assert.equal(parseFolderSearch({ results: 'x' }), null);
  assert.equal(parseFolderSearch(null), null);
});

test('the window may ask only for a folder inside the library, and a plain search', () => {
  assert.equal(parseFolderPath(''), '');
  assert.equal(parseFolderPath('A'), 'A');
  assert.equal(parseFolderPath('A/B c/1980s'), 'A/B c/1980s');
  for (const bad of ['..', 'A/../B', '/A', 'A/', 'A//B', '.', 'A/./B', 'A\0B', 'x'.repeat(1001), 5, null, undefined]) {
    assert.equal(parseFolderPath(bad), null, JSON.stringify(bad));
  }
  assert.equal(parseFolderQuery('  dredd '), 'dredd');
  for (const bad of ['', '   ', 'x'.repeat(201), 5, null]) assert.equal(parseFolderQuery(bad), null, JSON.stringify(bad));
});

test('a folder and a search are asked of the server with the path and the words encoded', async () => {
  const fake = await serve((url) => (url.includes('/search') ? [200, { results: [FILE] }] : [200, { folders: [FOLDER], files: [FILE] }]));
  try {
    const level = await fetchFolder(fake.address, 3, 'Judge Dredd/1980s & more');
    assert.equal(level.folders.length, 1);
    assert.equal((await fetchFolderSearch(fake.address, 3, 'dredd & co')).length, 1);
    await fetchFolder(fake.address, 3, '');
    assert.deepEqual(fake.calls, [
      '/api/library/tab/3/folder?path=Judge%20Dredd%2F1980s%20%26%20more',
      '/api/library/tab/3/search?q=dredd%20%26%20co',
      '/api/library/tab/3/folder?path=',
    ]);
  } finally {
    fake.close();
  }
});

test('a missing library, a library that is not folders, and an unreadable answer each get plain words', async () => {
  const fake = await serve((url) => (url.includes('/tab/1/') ? [404, {}] : url.includes('/tab/2/') ? [400, { detail: 'no' }] : [200, { hello: 1 }]));
  try {
    await assert.rejects(fetchFolder(fake.address, 1, ''), /no longer on the server/);
    await assert.rejects(fetchFolder(fake.address, 2, ''), /can't be shown as folders/);
    await assert.rejects(fetchFolderSearch(fake.address, 2, 'x'), /can't be shown as folders/);
    await assert.rejects(fetchFolder(fake.address, 3, ''), /can't read/);
    await assert.rejects(fetchFolderSearch(fake.address, 3, 'x'), /can't read/);
  } finally {
    fake.close();
  }
});
