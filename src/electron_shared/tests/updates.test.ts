// Update notices (v2.14 Item 13): what the server says is compared with the app's own version.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { fetchUpdates, useFetch } from '../server-request.ts';
import { RELEASES_PAGE, compareVersions, judge, parseVersion, safeReleaseUrl } from '../updates.ts';

const page = 'https://github.com/quixline/digib00age/releases/tag/v1.2.0';

test('versions are compared number by number, not as text', () => {
  assert.ok(compareVersions('1.10.0', '1.9.0')! > 0);
  assert.ok(compareVersions('1.2.0', '1.2.1')! < 0);
  assert.equal(compareVersions('1.2.0', '1.2.0'), 0);
  assert.equal(compareVersions('1.2', '1.2.0'), null);
  assert.equal(compareVersions('1.2.0-beta', '1.2.0'), null);
  assert.deepEqual(parseVersion(' 1.2.3 '), [1, 2, 3]);
});

test('a newer version is offered, with its page', () => {
  assert.deepEqual(judge({ version: '1.2.0', url: page }, '1.1.0'), { kind: 'newer', version: '1.2.0', url: page });
});

test('the same or an older version is current', () => {
  assert.deepEqual(judge({ version: '1.1.0', url: page }, '1.1.0'), { kind: 'current', version: '1.1.0' });
  assert.equal(judge({ version: '1.0.0', url: page }, '1.1.0').kind, 'current');
});

test('nothing told, or something unusable, is unknown and never an error', () => {
  assert.equal(judge(null, '1.1.0').kind, 'unknown');
  assert.equal(judge(undefined, '1.1.0').kind, 'unknown');
  assert.equal(judge({ version: 'soon', url: page }, '1.1.0').kind, 'unknown');
  assert.equal(judge({ version: 5, url: page } as never, '1.1.0').kind, 'unknown');
  assert.equal(judge({ version: '1.2.0', url: page }, 'dev').kind, 'unknown');
});

test('only a GitHub release page of this project is ever opened', () => {
  assert.equal(safeReleaseUrl(page), page);
  assert.equal(safeReleaseUrl(RELEASES_PAGE), RELEASES_PAGE);
  assert.equal(safeReleaseUrl('https://evil.example/releases'), RELEASES_PAGE);
  assert.equal(safeReleaseUrl('https://github.com/quixline/digib00age-evil/releases'), RELEASES_PAGE);
  assert.equal(safeReleaseUrl('file:///c:/windows/system32/calc.exe'), RELEASES_PAGE);
});

test('the answer is read from /api/updates', async (t) => {
  t.after(() => useFetch(fetch));
  let asked = '';
  useFetch(async (input) => {
    asked = String(input);
    return Response.json({ server: { version: '1.2.0', url: page }, android: null, desktop_reader: { version: '1.2.0', url: page } });
  });
  const answer = await fetchUpdates('http://a');
  assert.equal(asked, 'http://a/api/updates');
  assert.equal(answer?.desktop_reader?.version, '1.2.0');
  assert.equal(answer?.android, null);
});

test('a server too old to know the question says nothing is known', async (t) => {
  t.after(() => useFetch(fetch));
  useFetch(async () => new Response('', { status: 404 }));
  assert.deepEqual(await fetchUpdates('http://a'), { server: null, android: null, desktop_reader: null });
});

test('a server that does not answer, or answers rubbish, is null', async (t) => {
  t.after(() => useFetch(fetch));
  useFetch(async () => {
    throw new TypeError('fetch failed');
  });
  assert.equal(await fetchUpdates('http://a'), null);
  useFetch(async () => new Response('not json', { status: 200 }));
  assert.equal(await fetchUpdates('http://a'), null);
  useFetch(async () => new Response('null', { status: 200 }));
  assert.equal(await fetchUpdates('http://a'), null);
  useFetch(async () => new Response('', { status: 500 }));
  assert.equal(await fetchUpdates('http://a'), null);
});
