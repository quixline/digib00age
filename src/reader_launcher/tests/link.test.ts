import { test } from 'node:test';
import assert from 'node:assert/strict';
import { findLinkInArgv, parseLink } from '../src/shared/link.ts';

const ok = { ok: true, link: { server: 'http://localhost:9800', issueId: 12, theme: 'auto' } };

test('reads the link the web page builds', () => {
  assert.deepEqual(parseLink('digib00age://open?server=http%3A%2F%2Flocalhost%3A9800&issue=12'), ok);
});

test('reads the same link with the slash Windows adds', () => {
  assert.deepEqual(parseLink('digib00age://open/?server=http%3A%2F%2Flocalhost%3A9800&issue=12'), ok);
});

test('keeps an https server and an IPv6 address as they are', () => {
  for (const server of ['https://comics.example', 'http://[::1]:9800']) {
    const result = parseLink(`digib00age://open?server=${encodeURIComponent(server)}&issue=3`);
    assert.deepEqual(result, { ok: true, link: { server, issueId: 3, theme: 'auto' } });
  }
});

test('refuses anything else, with a reason', () => {
  for (const bad of [
    'http://open?server=http://a&issue=1', // wrong scheme
    'digib00age://read/12', // the Android link
    'digib00age://open?issue=1', // no server
    'digib00age://open?server=http://host', // no issue
    'digib00age://open?server=file:///c:/x&issue=1',
    'digib00age://open?server=http://u:p@host&issue=1',
    'digib00age://open?server=http://host/path&issue=1',
    'digib00age://open?server=http://host?x=1&issue=1',
    'digib00age://open?server=http://host%23top&issue=1',
    'digib00age://open?server=http://a&server=http://b&issue=1',
    'digib00age://open?server=http://host&issue=1&issue=2',
    'digib00age://open?server=http://host&issue=1&extra=1',
    'digib00age://open?server=http://host&issue=1&theme=blue',
    'digib00age://open?server=http://host&issue=1&theme=auto', // Auto is said by naming none
    'digib00age://open?server=http://host&issue=1&theme=',
    'digib00age://open?server=http://host&issue=1&theme=dark&theme=light',
    'digib00age://open?server=http://host&theme=dark',
    'digib00age://open/more?server=http://host&issue=1',
    'digib00age://open?server=http://host&issue=0',
    'digib00age://open?server=http://host&issue=1.5',
    'digib00age://open?server=http://host&issue=../1',
    'digib00age://open?server=http://host&issue=99999999999999999999',
    'not a link',
  ]) {
    const result = parseLink(bad);
    assert.equal(result.ok, false, bad);
    assert.ok(!result.ok && result.reason, bad);
  }
});

test('a link may name the web page\'s theme, light or dark', () => {
  for (const theme of ['light', 'dark']) {
    const result = parseLink(`digib00age://open?server=http%3A%2F%2Flocalhost%3A9800&issue=12&theme=${theme}`);
    assert.deepEqual(result, { ok: true, link: { server: 'http://localhost:9800', issueId: 12, theme } });
  }
});

test('finds the link among the arguments the app was started with', () => {
  assert.equal(findLinkInArgv(['electron.exe', '--flag', 'C:\\app', 'digib00age://open?x']), 'digib00age://open?x');
  assert.equal(findLinkInArgv(['electron.exe', 'C:\\app']), null);
});
