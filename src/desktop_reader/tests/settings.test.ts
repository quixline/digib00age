import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { TestContext } from 'node:test';
import {
  applySettingsPatch,
  createSettingsStore,
  DEFAULT_SETTINGS,
  nativeThemeSource,
  sanitise,
} from '../src/main/settings.ts';

function settingsFile(t: TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), 'db00-reader-settings-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return join(dir, 'settings.json');
}

test('the defaults match the mobile app: no server, online, Auto theme, Scroll, 25 titles', () => {
  assert.deepEqual(DEFAULT_SETTINGS, { server: null, offline: false, theme: 'auto', readingMode: 'scroll', titlesPerPage: 25 });
});

test('starts with the defaults when there is no file, and does not call that damaged', (t) => {
  const store = createSettingsStore(settingsFile(t));
  assert.deepEqual(store.get(), DEFAULT_SETTINGS);
  assert.equal(store.damaged(), false);
});

test('a file that is not settings is set aside and the defaults used', (t) => {
  const file = settingsFile(t);
  writeFileSync(file, '{not json');
  const store = createSettingsStore(file);
  assert.deepEqual(store.get(), DEFAULT_SETTINGS);
  assert.equal(store.damaged(), true);
  assert.equal(readFileSync(`${file}.damaged`, 'utf8'), '{not json');
});

test('each wrong value falls back by itself, and the valid ones are kept', () => {
  assert.deepEqual(sanitise({ server: 7, theme: 'purple', readingMode: 'page', titlesPerPage: 30 }), {
    ...DEFAULT_SETTINGS,
    readingMode: 'page',
  });
  assert.deepEqual(sanitise({ theme: 'dark', titlesPerPage: 100 }), { ...DEFAULT_SETTINGS, theme: 'dark', titlesPerPage: 100 });
  assert.deepEqual(sanitise(null), DEFAULT_SETTINGS);
});

test('a saved server is checked again when read: only a plain address is kept', () => {
  assert.equal(sanitise({ server: 'http://library:9800' }).server, 'http://library:9800');
  assert.equal(sanitise({ server: 'library' }).server, 'http://library:9800');
  for (const bad of ['', 'ftp://library', 'http://library:9800/comics', 'http://user:pw@library']) {
    assert.equal(sanitise({ server: bad }).server, null, bad);
  }
});

test('changes are kept for the next start, merged with what was there', (t) => {
  const file = settingsFile(t);
  createSettingsStore(file).save({ theme: 'light' });
  createSettingsStore(file).save({ readingMode: 'page', server: 'http://library:9800' });
  assert.deepEqual(createSettingsStore(file).get(), {
    server: 'http://library:9800',
    offline: false,
    theme: 'light',
    readingMode: 'page',
    titlesPerPage: 25,
  });
});

test('going offline is kept for the next start, and only true or false is taken (v2.18 Item 5)', (t) => {
  const file = settingsFile(t);
  const store = createSettingsStore(file);
  assert.equal(store.get().offline, false);
  assert.deepEqual(applySettingsPatch(store, { offline: 'yes' }), { ok: false, message: "That isn't offline or online." });
  assert.equal(applySettingsPatch(store, { offline: true }).ok, true);
  assert.equal(createSettingsStore(file).get().offline, true);
  assert.equal(sanitise({ offline: 'true' }).offline, false);
});

test('nothing invalid is ever written, whatever is passed in', (t) => {
  const file = settingsFile(t);
  const store = createSettingsStore(file);
  store.save({ theme: 'nonsense' as never, titlesPerPage: 7 as never });
  assert.deepEqual(JSON.parse(readFileSync(file, 'utf8')), DEFAULT_SETTINGS);
});

test('the file is written whole: no half-written copy is left behind', (t) => {
  const file = settingsFile(t);
  createSettingsStore(file).save({ theme: 'dark' });
  assert.equal(existsSync(`${file}.tmp`), false);
});

test('a window change keeps the server as its origin, from the address as typed', (t) => {
  const store = createSettingsStore(settingsFile(t));
  const result = applySettingsPatch(store, { server: '  Library  ' });
  assert.deepEqual(result.ok && result.settings.server, 'http://library:9800');
  assert.equal(store.get().server, 'http://library:9800');
});

test('an empty or null server clears it', (t) => {
  const store = createSettingsStore(settingsFile(t));
  store.save({ server: 'http://library:9800' });
  for (const cleared of [null, '', '   ']) {
    store.save({ server: 'http://library:9800' });
    const result = applySettingsPatch(store, { server: cleared });
    assert.equal(result.ok && result.settings.server, null, String(cleared));
  }
});

test('a bad address is refused with the reason, and nothing changes', (t) => {
  const store = createSettingsStore(settingsFile(t));
  store.save({ server: 'http://library:9800' });
  const result = applySettingsPatch(store, { server: 'library 9800', theme: 'dark' });
  assert.equal(result.ok, false);
  assert.match(!result.ok ? result.message : '', /doesn't look like a server address/);
  assert.deepEqual(store.get(), { ...DEFAULT_SETTINGS, server: 'http://library:9800' });
});

test('values outside the choices are refused, each with its own message', (t) => {
  const store = createSettingsStore(settingsFile(t));
  const message = (patch: unknown) => {
    const result = applySettingsPatch(store, patch);
    assert.equal(result.ok, false, JSON.stringify(patch));
    return result.ok ? '' : result.message;
  };
  assert.match(message({ theme: 'purple' }), /Auto, Light or Dark/);
  assert.match(message({ readingMode: 'spread' }), /Scroll or Page/);
  assert.match(message({ titlesPerPage: 30 }), /25, 50, 75, 100/);
  assert.match(message({ server: 5 }), /isn't a server address/);
  assert.match(message(null), /isn't a settings change/);
  assert.match(message([]), /isn't a settings change/);
  assert.match(message('theme'), /isn't a settings change/);
  assert.deepEqual(store.get(), DEFAULT_SETTINGS);
});

test('a valid change to the other settings is accepted', (t) => {
  const store = createSettingsStore(settingsFile(t));
  const result = applySettingsPatch(store, { theme: 'dark', readingMode: 'page', titlesPerPage: 75 });
  assert.deepEqual(result.ok && result.settings, { ...DEFAULT_SETTINGS, theme: 'dark', readingMode: 'page', titlesPerPage: 75 });
});

test('a settings file that cannot be written says so plainly and keeps the old settings', (t) => {
  const blocker = settingsFile(t);
  writeFileSync(blocker, 'x'); // a file where a folder is needed
  const store = createSettingsStore(join(blocker, 'settings.json'));
  const result = applySettingsPatch(store, { theme: 'dark' });
  assert.equal(result.ok, false);
  assert.match(!result.ok ? result.message : '', /Couldn't save your settings/);
  assert.equal(store.get().theme, 'auto');
});

test("Electron's 'system' theme is the app's Auto", () => {
  assert.equal(nativeThemeSource('auto'), 'system');
  assert.equal(nativeThemeSource('light'), 'light');
  assert.equal(nativeThemeSource('dark'), 'dark');
});
