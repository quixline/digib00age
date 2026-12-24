import { test } from 'node:test';
import assert from 'node:assert/strict';
import { isUnprotectedAddress, parseServerAddress } from '../server.ts';

const accepted: [string, string][] = [
  ['library:9800', 'http://library:9800'], // no scheme: http, as a library on your own network is reached
  ['  library:9800  ', 'http://library:9800'],
  ['http://library:9800', 'http://library:9800'],
  ['HTTP://Library:9800/', 'http://library:9800'],
  ['localhost:9800', 'http://localhost:9800'],
  ['192.168.0.5:9800', 'http://192.168.0.5:9800'],
  ['library', 'http://library:9800'], // no scheme and no port: the port digib00age uses
  ['192.168.0.5', 'http://192.168.0.5:9800'],
  ['localhost', 'http://localhost:9800'],
  ['[::1]', 'http://[::1]:9800'],
  ['library:80', 'http://library'], // a typed port is kept, even a standard one
  ['library:443', 'http://library:443'],
  ['http://library', 'http://library'], // a typed scheme keeps its standard port
  ['http://library:80', 'http://library'],
  ['[::1]:9800', 'http://[::1]:9800'],
  ['https://library.example', 'https://library.example'], // only if typed
];
for (const [typed, origin] of accepted) {
  test(`"${typed}" is the server ${origin}`, () => {
    assert.deepEqual(parseServerAddress(typed), { ok: true, origin });
  });
}

const refused = [
  '',
  '   ',
  'library:9800/comics',
  'library:9800/?x=1',
  'library:9800#top',
  'http://user:secret@library:9800',
  'ftp://library',
  'file:///c:/comics',
  'digib00age://open?server=http%3A%2F%2Flibrary&issue=1',
  'javascript:alert(1)',
  'library 9800',
  'http://',
];
for (const typed of refused) {
  test(`"${typed}" is refused, with a reason that never mentions https`, () => {
    const result = parseServerAddress(typed);
    assert.equal(result.ok, false);
    if (result.ok) return;
    assert.ok(result.reason.length > 0);
    assert.doesNotMatch(result.reason, /https/i);
  });
}

test('an address with something after the port says to leave it off', () => {
  for (const typed of ['library:9800/comics', 'library:9800/?x=1', 'library:9800#top']) {
    const result = parseServerAddress(typed);
    assert.ok(!result.ok && /nothing after the port/.test(result.reason), typed);
  }
});

test('an address that is not one gives an example in the form people type', () => {
  const result = parseServerAddress('library 9800');
  assert.ok(!result.ok && result.reason.includes('localhost:9800'));
});

test('plain http to an address outside the home network is flagged', () => {
  for (const typed of ['comics.example.com', 'http://comics.example.com:9800', '8.8.8.8', '172.32.0.1', '172.15.0.1', '192.169.1.1', '11.0.0.1']) {
    assert.equal(isUnprotectedAddress(typed), true, typed);
  }
});

test('https, this computer and the home network are not flagged', () => {
  for (const typed of [
    'https://comics.example.com', 'localhost', 'localhost:9800', '127.0.0.1', '10.1.2.3', '172.16.0.1', '172.31.255.1', '192.168.1.10',
    '169.254.1.1', 'library', 'library:9800', 'nas.local', 'nas.lan', 'nas.home', 'http://[::1]:9800', 'http://[fd12::1]', 'http://[fe80::1]',
  ]) {
    assert.equal(isUnprotectedAddress(typed), false, typed);
  }
});

// BUG-2026-12-23-A: a number still being typed is never flagged, so the notice doesn't flash on and off. The same cases
// are in the tablet's tests (flutter_app/test/server_answers_test.dart).
test('an address of numbers still being typed is not flagged', () => {
  for (const typed of [
    '192', '192.168', '192.168.1', '192.168.1.', 'http://192.168.1.', '10.', '10.0.0.', '172.20.', '203.0.113.', '8.8.8.',
    'http://192.168:9800', '1.2.3.4.5',
  ]) {
    assert.equal(isUnprotectedAddress(typed), false, typed);
  }
});

test('a finished outside address is still flagged, numbers or a name', () => {
  for (const typed of ['203.0.113.5', 'http://203.0.113.5:9800', 'comics.example.com', 'http://comics.example.com:9800']) {
    assert.equal(isUnprotectedAddress(typed), true, typed);
  }
  assert.equal(isUnprotectedAddress('192.168.1.10'), false);
});

test('an address that is not valid is not flagged', () => {
  for (const typed of ['', '   ', 'ftp://example.com', 'example.com/path']) assert.equal(isUnprotectedAddress(typed), false, typed);
});
