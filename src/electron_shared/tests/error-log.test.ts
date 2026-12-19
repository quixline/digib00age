// The error log shared by the Electron apps (v2.14 Item 9): always on, 1 MB and one older copy, scrubbed, and quiet about repeats.
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, test } from 'node:test';
import { createLog, describeError, log, runningLog, scrub, startLog } from '../error-log.ts';

let dir: string;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), 'errlog-'));
});
afterEach(() => rmSync(dir, { recursive: true, force: true }));

const text = (file: string) => readFileSync(file, 'utf8');

test('a line has a time, a level and an area, and an error adds what went wrong', () => {
  const file = join(dir, 'a.log');
  const l = createLog(file);

  l.line('warn', 'sync', "Couldn't send 2 places", Object.assign(new Error('socket hang up'), { code: 'ECONNRESET' }));

  const line = text(file).trim();
  assert.match(line, /^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d WARN  sync: Couldn't send 2 places — Error \(ECONNRESET\): socket hang up$/);
});

test('an error line keeps the stack, a warning only the message', () => {
  const failure = new Error('boom');

  assert.match(describeError(failure, true), /boom[\s\S]*\n\s+at /);
  assert.equal(describeError(failure), 'Error: boom');
  assert.equal(describeError('plain'), 'plain');
});

test('the log stops at its size and keeps one older copy', () => {
  const file = join(dir, 'a.log');
  const l = createLog(file, { maxBytes: 2000 });

  for (let i = 0; i < 100; i++) l.line('info', 'x', `line ${i} ${'y'.repeat(100)}`);

  assert.ok(existsSync(`${file}.1`));
  assert.ok(!existsSync(`${file}.2`));
  assert.ok(statSync(file).size <= 2000 + 300);
  assert.ok(text(file).includes('line 99'));
});

test('the same line again within a minute is written once and then counted', () => {
  const file = join(dir, 'a.log');
  let at = 1_000_000;
  const l = createLog(file, { now: () => at });

  for (let i = 0; i < 5; i++) {
    l.line('warn', 'sync', 'server down');
    at += 1000;
  }
  l.line('warn', 'sync', 'something else');

  const lines = text(file).trim().split('\n');
  assert.equal(lines.length, 3);
  assert.match(lines[1], /the line above repeated 4 more times/);
  assert.match(lines[2], /something else/);
});

test('the same line a minute later is written again', () => {
  const file = join(dir, 'a.log');
  let at = 1_000_000;
  const l = createLog(file, { now: () => at });

  l.line('warn', 'sync', 'server down');
  at += 61_000;
  l.line('warn', 'sync', 'server down');

  assert.equal(text(file).trim().split('\n').length, 2);
});

test('a count still waiting is written by flush and by reading the recent lines', () => {
  const file = join(dir, 'a.log');
  const l = createLog(file);
  l.line('warn', 'a', 'again');
  l.line('warn', 'a', 'again');

  const recent = l.recent();

  assert.equal(recent.length, 2);
  assert.match(recent[1], /repeated 1 more time$/);
});

test('recent gives the last lines, older copy first', () => {
  const file = join(dir, 'a.log');
  writeFileSync(`${file}.1`, 'old 1\nold 2\n');
  writeFileSync(file, 'new 1\nnew 2\n');

  assert.deepEqual(createLog(file).recent(3), ['old 2', 'new 1', 'new 2']);
});

test('the home folder becomes a tilde, in either slash and doubled in JSON', () => {
  const home = 'C:\\Users\\Tez';

  const out = scrub('C:\\Users\\Tez\\Comics\\a.cbz and C:/Users/Tez/b.cbz and "C:\\\\Users\\\\Tez\\\\c"', home);

  assert.ok(!out.includes('Tez'), out);
  assert.equal(out.match(/~/g)?.length, 3);
});

test('a secret in an address, and a password in a link, are removed', () => {
  const out = scrub('GET http://u:hunter2@host/x?api_key=abc123&page=2 token=zzz');

  assert.ok(!/hunter2|abc123|zzz/.test(out), out);
  assert.ok(out.includes('page=2'));
});

test('the server address is replaced wherever it appears, and ordinary text is left alone', () => {
  const out = scrub('The server at http://192.168.0.151:9800 didn\'t answer. Scan done.', undefined, ['http://192.168.0.151:9800', null]);

  assert.equal(out, "The server at <server> didn't answer. Scan done.");
});

test('the file gets the scrubbed text', () => {
  const file = join(dir, 'a.log');
  const l = createLog(file, { home: '/home/tez', hidden: () => ['http://nas:9800'] });

  l.line('warn', 'server', 'http://nas:9800 failed to open /home/tez/Comics/a.cbz');

  assert.ok(text(file).includes('<server> failed to open ~/Comics/a.cbz'));
});

test('a log that cannot be written does nothing and does not throw', () => {
  const blocker = join(dir, 'file');
  writeFileSync(blocker, 'not a folder');

  createLog(join(blocker, 'sub', 'a.log')).line('error', 'x', 'nowhere to go');
});

test('logging before the log is started does nothing; after, it goes to the file', () => {
  log.warn('a', 'before'); // no file, no error
  const file = join(dir, 'a.log');

  startLog(file);
  log.info('app', 'started');
  log.error('app', 'failed', new Error('why'));

  assert.equal(runningLog()?.file, file);
  const out = text(file);
  assert.ok(out.includes('INFO  app: started'));
  assert.ok(out.includes('ERROR app: failed'));
  assert.ok(!out.includes('before'));
});
