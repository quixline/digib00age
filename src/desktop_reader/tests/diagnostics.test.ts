// The diagnostic report (v2.14 Item 9).
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buildReport, type ReportInput } from '../src/main/diagnostics.ts';

const input = (change: Partial<ReportInput> = {}): ReportInput => ({
  name: 'digib00age Reader',
  version: '1.1.0',
  platform: 'win32',
  arch: 'x64',
  system: 'Windows_NT 10.0.26300',
  electron: '45.6.1',
  chromium: '140.0',
  node: '24.1.0',
  installed: true,
  settings: { server: 'http://192.168.0.151:9800', offline: false, theme: 'dark', readingMode: 'page', titlesPerPage: 25 },
  settingsDamaged: false,
  server: { set: true, reachable: true, version: '1.1.0' },
  library: { working: true, folders: 2, foldersUnreachable: 1, files: 120, openedOnTheirOwn: 3, matchedToServer: 100, waitingToBeRead: 4 },
  logLines: ['2026-12-19 10:00:00 WARN  sync: Could not send 1 saved place(s)'],
  now: new Date('2026-12-19T10:30:00Z'),
  home: 'C:\\Users\\Tez',
  hidden: ['http://192.168.0.151:9800'],
  ...change,
});

test('the report says what is running, how it is set up and what the library holds', () => {
  const report = buildReport(input());

  for (const part of [
    'Version: 1.1.0',
    'Install: installed',
    'Platform: win32 x64 (Windows_NT 10.0.26300)',
    'Electron: 45.6.1, Chromium 140.0, Node 24.1.0',
    'Theme: dark',
    'Reading mode: page',
    'Server set: yes',
    'Gone offline: no',
    'Answered just now: yes',
    'Server version: 1.1.0',
    'Watched folders: 2 (1 could not be listed)',
    'Comics listed: 120 (3 opened on their own)',
    'Matched to the server: 100',
    'Still waiting to be read: 4',
    'Made: 2026-12-19 10:30:00 UTC',
  ]) {
    assert.ok(report.includes(part), part);
  }
});

test('the report says when the app has gone offline (v2.18 Item 5)', () => {
  const report = buildReport(input({ settings: { ...input().settings, offline: true }, server: { set: true, reachable: false, version: null } }));

  assert.ok(report.includes('Gone offline: yes'));
  assert.ok(report.includes('Answered just now: no'));
});

test('the last log lines are in it, and an empty log says so', () => {
  assert.ok(buildReport(input()).includes('WARN  sync: Could not send 1 saved place(s)'));
  assert.ok(buildReport(input({ logLines: [] })).includes('(the log is empty)'));
});

test("the server's address never appears, even in a log line", () => {
  const report = buildReport(input({ logLines: ["The server at http://192.168.0.151:9800 didn't answer."] }));

  assert.ok(!report.includes('192.168.0.151'));
  assert.ok(report.includes("The server at <server> didn't answer."));
});

test('the home folder is shown as a tilde', () => {
  const report = buildReport(input({ logLines: ["Can't open C:\\Users\\Tez\\Comics\\a.cbz"] }));

  assert.ok(!report.includes('Tez'));
  assert.ok(report.includes("Can't open ~\\Comics\\a.cbz"));
});

test('no server set leaves out the questions about it', () => {
  const report = buildReport(input({ server: { set: false, reachable: false, version: null } }));

  assert.ok(report.includes('Server set: no'));
  assert.ok(!report.includes('Answered just now'));
});

test('a server that answered with no version says unknown; an unreachable one says no', () => {
  assert.ok(buildReport(input({ server: { set: true, reachable: true, version: null } })).includes('Server version: unknown'));
  assert.ok(buildReport(input({ server: { set: true, reachable: false, version: null } })).includes('Answered just now: no'));
});

test('a library database that did not open, and a run from the code folder, are said', () => {
  const report = buildReport(input({ installed: false, library: { ...input().library, working: false } }));

  assert.ok(report.includes('Library database working: no'));
  assert.ok(report.includes('Install: run from the code folder'));
});

test('the footer says what is left out', () => {
  assert.ok(buildReport(input()).includes("Not included: the server's address, the list of watched folders"));
});

test('the report says when the app came from the Microsoft Store', () => {
  assert.ok(buildReport(input({ store: true })).includes('Install: from the Microsoft Store'));
  assert.ok(!buildReport(input()).includes('Microsoft Store'));
});
