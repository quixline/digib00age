// Two start-up choices the Launcher makes, kept apart from Electron so they can be tested (review minors #9 and #10).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { join } from 'node:path';
import { protocolRegistration, rendererTarget } from '../src/main/startup.ts';

test('the installed app registers the link as itself, on every system', () => {
  for (const platform of ['win32', 'linux', 'darwin']) assert.equal(protocolRegistration(true, platform), 'plain', platform);
});

test('a code folder run on Windows registers the link to point back at the code folder', () => {
  assert.equal(protocolRegistration(false, 'win32'), 'with-code-folder');
});

// On Linux the dev script (scripts/register-linux-dev.sh) is the one that points links at the code folder; the app doing
// it as well could overwrite the script's entry with a different one (xdg-mime query default x-scheme-handler/digib00age).
test('a code folder run on Linux leaves the link to the dev script', () => {
  assert.equal(protocolRegistration(false, 'linux'), 'none');
});

test('a code folder run on anything else does not touch the link', () => {
  assert.equal(protocolRegistration(false, 'darwin'), 'none');
});

test('the built page is loaded, unless a dev server is named in development', () => {
  const dir = '/app/out/renderer';
  assert.deepEqual(rendererTarget({ packaged: false, devUrl: 'http://localhost:5173', pagesFolder: dir }), {
    kind: 'url',
    url: 'http://localhost:5173',
  });
  assert.deepEqual(rendererTarget({ packaged: false, devUrl: undefined, pagesFolder: dir }), {
    kind: 'file',
    file: join(dir, 'index.html'),
  });
});

test('an installed app never loads a page from an address', () => {
  assert.equal(rendererTarget({ packaged: true, devUrl: 'http://localhost:5173', pagesFolder: '/app/out/renderer' }).kind, 'file');
});

test('only a dev server on this computer is loaded from', () => {
  for (const devUrl of ['https://example.com/', 'http://192.168.0.5:5173', 'file:///etc/passwd', 'javascript:alert(1)', 'not a url', '']) {
    assert.equal(rendererTarget({ packaged: false, devUrl, pagesFolder: '/app/out/renderer' }).kind, 'file', devUrl);
  }
  for (const devUrl of ['http://localhost:5173', 'http://127.0.0.1:5173', 'http://[::1]:5173']) {
    assert.equal(rendererTarget({ packaged: false, devUrl, pagesFolder: '/app/out/renderer' }).kind, 'url', devUrl);
  }
});
