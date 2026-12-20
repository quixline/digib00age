// Extra Electron hardening shared by both apps (Reader Launcher review minor #13): only the app's own pages may send
// messages to the main process, and no page may be given a permission.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { denyAllPermissions, guardIpc, isOwnPage, senderIsOwnPage, switchOffSpellChecker } from '../hardening.ts';

const rules = { pageFolderUrl: 'file:///C:/Apps/Reader/resources/app.asar/out/renderer/' };

test('a page inside the app is its own, whatever follows the file name', () => {
  assert.equal(isOwnPage('file:///C:/Apps/Reader/resources/app.asar/out/renderer/index.html', rules), true);
  assert.equal(isOwnPage('file:///C:/Apps/Reader/resources/app.asar/out/renderer/index.html#about', rules), true);
  assert.equal(isOwnPage('file:///c:/apps/reader/resources/app.asar/out/renderer/index.html', rules), true, 'drive letter case');
});

test('nothing else is the app\'s own page', () => {
  for (const url of [
    'https://example.com/',
    'http://localhost:9800/',
    'file:///C:/Users/me/evil.html',
    'file:///C:/Apps/Reader/resources/app.asar/out/renderer/../../evil.html',
    'file:///C:/Apps/Reader/resources/app.asar/out/renderer', // the folder itself, not a page in it
    'about:blank',
    'dgb-server://page/1',
    '',
  ]) {
    assert.equal(isOwnPage(url, rules), false, url);
  }
});

test('in development the dev server\'s own address counts, and only when told so', () => {
  const dev = { ...rules, devOrigin: 'http://localhost:5173' };
  assert.equal(isOwnPage('http://localhost:5173/index.html', dev), true);
  assert.equal(isOwnPage('http://localhost:5173/', dev), true);
  assert.equal(isOwnPage('http://localhost:5174/', dev), false);
  assert.equal(isOwnPage('http://localhost:5173/', rules), false);
});

test('a message counts only from the top frame of an own page', () => {
  const page = 'file:///C:/Apps/Reader/resources/app.asar/out/renderer/index.html';
  assert.equal(senderIsOwnPage({ senderFrame: { url: page, parent: null } }, rules), true);
  assert.equal(senderIsOwnPage({ senderFrame: { url: page, parent: {} } }, rules), false, 'a frame inside the page');
  assert.equal(senderIsOwnPage({ senderFrame: { url: 'https://example.com/', parent: null } }, rules), false);
  assert.equal(senderIsOwnPage({ senderFrame: null }, rules), false, 'a frame that is already gone');
  assert.equal(senderIsOwnPage({}, rules), false);
});

function fakeIpc() {
  const registered = new Map<string, (event: unknown, ...args: unknown[]) => unknown>();
  const ipc = {
    handle: (channel: string, listener: (event: unknown, ...args: unknown[]) => unknown) => void registered.set(`handle ${channel}`, listener),
    on: (channel: string, listener: (event: unknown, ...args: unknown[]) => unknown) => void registered.set(`on ${channel}`, listener),
    once: (channel: string, listener: (event: unknown, ...args: unknown[]) => unknown) => void registered.set(`once ${channel}`, listener),
  };
  return { ipc, registered };
}

test('a guarded handler runs for an own page and refuses anything else, with the arguments passed through', async () => {
  const { ipc, registered } = fakeIpc();
  guardIpc(ipc, (event) => (event as { ok: boolean }).ok);
  const seen: unknown[][] = [];
  ipc.handle('getState', (_event, ...args) => {
    seen.push(args);
    return 'state';
  });

  const handler = registered.get('handle getState')!;
  assert.equal(await handler({ ok: true }, 1, 'two'), 'state');
  assert.deepEqual(seen, [[1, 'two']]);
  assert.throws(() => handler({ ok: false }, 1), /didn't come from the app/);
  assert.equal(seen.length, 1, 'the handler did not run for the stranger');
});

test('a listener for a one-way message is skipped, not thrown at, for a stranger', () => {
  const { ipc, registered } = fakeIpc();
  guardIpc(ipc, (event) => (event as { ok: boolean }).ok);
  let ran = 0;
  ipc.on('ping', () => void ran++);
  ipc.once('pong', () => void ran++);

  registered.get('on ping')!({ ok: false });
  registered.get('once pong')!({ ok: false });
  assert.equal(ran, 0);
  registered.get('on ping')!({ ok: true });
  assert.equal(ran, 1);
});

test('every permission a page asks for is refused, asked or checked', () => {
  let request: ((contents: unknown, permission: string, callback: (granted: boolean) => void) => void) | null = null;
  let check: ((contents: unknown, permission: string) => boolean) | null = null;
  let device: (() => boolean) | null = null;
  denyAllPermissions({
    setPermissionRequestHandler: (handler) => void (request = handler),
    setPermissionCheckHandler: (handler) => void (check = handler),
    setDevicePermissionHandler: (handler) => void (device = handler),
  });

  const answers: boolean[] = [];
  for (const permission of ['media', 'geolocation', 'notifications', 'clipboard-read', 'fullscreen']) {
    request!(null, permission, (granted) => answers.push(granted));
    assert.equal(check!(null, permission), false, permission);
  }
  assert.deepEqual(answers, [false, false, false, false, false]);
  assert.equal(device!(), false);
});

// On Linux, Electron downloads a spelling dictionary from Google as soon as an app starts, unless the language list is
// emptied; switching the checker off alone does not stop it (measured with Electron 45, v2.15 Item 3).
test('the spell checker is switched off and left with no language to fetch a dictionary for', () => {
  let languages: string[] | null = null;
  let enabled: boolean | null = null;
  switchOffSpellChecker({
    setSpellCheckerLanguages: (list) => void (languages = list),
    setSpellCheckerEnabled: (on) => void (enabled = on),
  });
  assert.deepEqual(languages, []);
  assert.equal(enabled, false);
});
