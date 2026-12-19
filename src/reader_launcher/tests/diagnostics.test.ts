// The diagnostic report and the log lines a failed Read leaves (v2.14 Item 9).
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, test } from 'node:test';
import { startLog } from '../../electron_shared/error-log.ts';
import { buildReport, type ReportInput } from '../src/main/diagnostics.ts';
import { createLinkHandler } from '../src/main/handler.ts';
import type { SettingsStore } from '../src/main/settings.ts';
import type { Settings } from '../src/shared/types.ts';

const input = (change: Partial<ReportInput> = {}): ReportInput => ({
  name: 'digib00age Reader Launcher',
  version: '1.1.0',
  platform: 'win32',
  arch: 'x64',
  system: 'Windows_NT 10.0.26300',
  electron: '45.6.1',
  installed: true,
  theme: 'dark',
  reader: { chosen: true, isDefault: false, exists: true },
  servers: [{ reachable: true, version: '1.1.0' }, { reachable: false, version: null }],
  settingsDamaged: false,
  logLines: ['2026-12-19 10:00:00 WARN  link: The server at <server> did not answer.'],
  now: new Date('2026-12-19T10:30:00Z'),
  home: 'C:\\Users\\Tez',
  hidden: ['http://192.168.0.151:9800'],
  ...change,
});

test('the report says what is running, how it is set up and what each server said', () => {
  const report = buildReport(input());

  for (const part of [
    'Version: 1.1.0',
    'Install: installed',
    'Platform: win32 x64 (Windows_NT 10.0.26300)',
    'Theme: dark',
    'Reader program: chosen by you, found',
    'Allowed: 2',
    'Server 1: answered, version 1.1.0',
    'Server 2: no answer',
    'Made: 2026-12-19 10:30:00 UTC',
  ]) {
    assert.ok(report.includes(part), part);
  }
});

test("a server's address never appears, and neither does the home folder", () => {
  const report = buildReport(
    input({ logLines: ["Couldn't open C:\\Users\\Tez\\Comics\\a.cbz from http://192.168.0.151:9800"] }),
  );

  assert.ok(!report.includes('192.168.0.151') && !report.includes('Tez'));
  assert.ok(report.includes("Couldn't open ~\\Comics\\a.cbz from <server>"));
});

test('no reader, the installed Desktop Reader, and a reader that has gone are each said', () => {
  assert.ok(buildReport(input({ reader: { chosen: false, isDefault: false, exists: false } })).includes('Reader program: none chosen'));
  assert.ok(buildReport(input({ reader: { chosen: true, isDefault: true, exists: true } })).includes('the installed Desktop Reader, found'));
  assert.ok(buildReport(input({ reader: { chosen: true, isDefault: false, exists: false } })).includes('NOT FOUND'));
});

test('no allowed server and an empty log are said plainly', () => {
  const report = buildReport(input({ servers: [], logLines: [] }));

  assert.ok(report.includes('Allowed: 0'));
  assert.ok(report.includes('(the log is empty)'));
});

let dir: string;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), 'launcher-log-'));
});
afterEach(() => rmSync(dir, { recursive: true, force: true }));

test('a Read that fails is in the log with the words the person saw, and the server address is not', async () => {
  const file = join(dir, 'reader-launcher.log');
  const server = 'http://library:9800';
  startLog(file, { hidden: () => [server] });
  const settings: Settings = { externalReader: '/opt/reader', trustedServers: [server], theme: 'auto' };
  const store = { get: () => settings, damaged: () => false } as unknown as SettingsStore;
  const handle = createLinkHandler({
    settings: store,
    confirmServer: async () => true,
    fetchIssue: async () => {
      throw new Error(`The server at ${server} didn't answer.`);
    },
    download: async () => ({ file: '/x', reused: false }),
    openExternal: async () => {},
    programExists: () => true,
    discard: async () => {},
    report: () => {},
    applyTheme: () => {},
  });

  await handle(`digib00age://open?server=${encodeURIComponent(server)}&issue=3`);

  const text = readFileSync(file, 'utf8');
  assert.ok(text.includes("WARN  link: The server at <server> didn't answer."), text);
  assert.ok(!text.includes('library:9800'));
});
