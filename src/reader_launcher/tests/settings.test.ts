import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { TestContext } from 'node:test';
import { createSettingsStore } from '../src/main/settings.ts';

const empty = { externalReader: null, trustedServers: [], theme: 'auto' };

function settingsFile(t: TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), 'db00-settings-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return join(dir, 'settings.json');
}

test('starts empty when there is no settings file', (t) => {
  assert.deepEqual(createSettingsStore(settingsFile(t)).get(), empty);
});

test('starts empty when the settings file is damaged', (t) => {
  const file = settingsFile(t);
  for (const content of ['{not json', 'null', '[]']) {
    writeFileSync(file, content);
    assert.deepEqual(createSettingsStore(file).get(), empty, content);
  }
});

test('ignores values of the wrong type', (t) => {
  const file = settingsFile(t);
  writeFileSync(file, JSON.stringify({ externalReader: 7, trustedServers: 'http://a' }));
  assert.deepEqual(createSettingsStore(file).get(), empty);

  writeFileSync(file, JSON.stringify({ externalReader: '', trustedServers: [1, 'http://a', null] }));
  assert.deepEqual(createSettingsStore(file).get(), { externalReader: null, trustedServers: ['http://a'], theme: 'auto' });
});

test('keeps the reader program for the next start, and can clear it', (t) => {
  const file = settingsFile(t);
  createSettingsStore(file).setExternalReader('C:\\Program Files\\CDisplayEx\\CDisplayEx.exe');
  assert.equal(createSettingsStore(file).get().externalReader, 'C:\\Program Files\\CDisplayEx\\CDisplayEx.exe');

  createSettingsStore(file).setExternalReader(null);
  assert.equal(createSettingsStore(file).get().externalReader, null);
});

test('stores a trusted server once and can remove it', (t) => {
  const file = settingsFile(t);
  const store = createSettingsStore(file);
  store.trust('http://localhost:9800');
  assert.deepEqual(store.trust('http://localhost:9800').trustedServers, ['http://localhost:9800']);
  assert.deepEqual(createSettingsStore(file).get().trustedServers, ['http://localhost:9800']);

  assert.deepEqual(store.remove('http://localhost:9800').trustedServers, []);
  assert.deepEqual(createSettingsStore(file).get(), empty);
});

test('creates the folder for its file if it is not there yet', (t) => {
  const file = join(settingsFile(t), '..', 'new', 'settings.json');
  createSettingsStore(file).trust('http://a');
  assert.deepEqual(createSettingsStore(file).get().trustedServers, ['http://a']);
});

test('a damaged settings file is set aside and reported', (t) => {
  const file = settingsFile(t);
  writeFileSync(file, '{not json');
  const store = createSettingsStore(file);

  assert.deepEqual(store.get(), empty);

  assert.equal(store.damaged(), true);
  assert.equal(readFileSync(`${file}.damaged`, 'utf8'), '{not json');
  assert.equal(existsSync(file), false);
});

test('a missing or healthy settings file is not reported as damaged', (t) => {
  const file = settingsFile(t);
  const store = createSettingsStore(file);
  store.get();
  assert.equal(store.damaged(), false);

  store.trust('http://a');
  store.get();
  assert.equal(store.damaged(), false);
});

test('a settings file that cannot be written says so plainly', (t) => {
  const blocker = settingsFile(t);
  writeFileSync(blocker, 'x'); // a file where a folder is needed
  const store = createSettingsStore(join(blocker, 'settings.json'));
  assert.throws(() => store.trust('http://a'), /Couldn't save your settings/);
});

const DEFAULT = '/usr/bin/digib00age-reader';

test('with no reader chosen the default one is used, and marked as the default', (t) => {
  const store = createSettingsStore(settingsFile(t), () => DEFAULT);
  assert.deepEqual(store.get(), { externalReader: DEFAULT, trustedServers: [], theme: 'auto', defaultReader: true });
});

test('a chosen reader wins over the default, and clearing goes back to it', (t) => {
  const store = createSettingsStore(settingsFile(t), () => DEFAULT);
  assert.deepEqual(store.setExternalReader('/usr/bin/CDisplayEx'), { externalReader: '/usr/bin/CDisplayEx', trustedServers: [], theme: 'auto' });
  assert.deepEqual(store.setExternalReader(null), { externalReader: DEFAULT, trustedServers: [], theme: 'auto', defaultReader: true });
});

test('the default is never saved as a choice, so it follows what is installed', (t) => {
  const file = settingsFile(t);
  let there: string | null = DEFAULT;
  const store = createSettingsStore(file, () => there);
  assert.equal(store.trust('http://a').externalReader, DEFAULT);
  assert.equal(JSON.parse(readFileSync(file, 'utf8')).externalReader, null);
  assert.equal(store.remove('http://a').externalReader, DEFAULT);
  assert.equal(JSON.parse(readFileSync(file, 'utf8')).externalReader, null);

  there = null; // uninstalled
  assert.deepEqual(store.get(), empty);
});

test('remembers the theme, and reads anything else as Auto', (t) => {
  const file = settingsFile(t);
  assert.equal(createSettingsStore(file).setTheme('dark').theme, 'dark');
  assert.equal(createSettingsStore(file).get().theme, 'dark');
  writeFileSync(file, JSON.stringify({ theme: 'purple' }));
  assert.equal(createSettingsStore(file).get().theme, 'auto');
});
