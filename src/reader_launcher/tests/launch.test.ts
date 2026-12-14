import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as wait } from 'node:timers/promises';
import type { TestContext } from 'node:test';
import { defaultReader, openExternal, startFailureText } from '../src/main/launch.ts';

function scratch(t: TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), 'db00-launch-'));
  t.after(() => rmSync(dir, { recursive: true, force: true, maxRetries: 10 }));
  return dir;
}

test('starts the program with the file as its argument, spaces and all', async (t) => {
  const dir = scratch(t);
  const file = join(dir, 'my comic & more.mjs'); // run by node, standing in for a reader
  writeFileSync(file, `import { writeFileSync } from 'node:fs';
writeFileSync(process.argv[1] + '.opened', String(process.argv.length));`);

  await openExternal(process.execPath, file);

  for (let i = 0; i < 100 && !existsSync(`${file}.opened`); i++) await wait(50);
  assert.equal(existsSync(`${file}.opened`), true);
  // node's own argv is [node, the script]: 2 means the file was the only argument, with nothing added after it (minor #11)
  assert.equal(readFileSync(`${file}.opened`, 'utf8'), '2');
});

test('names the program when it cannot be started', async (t) => {
  const dir = scratch(t);
  const missing = join(dir, 'gone.exe');
  const notAProgram = join(dir, 'notes.txt');
  writeFileSync(notAProgram, 'not a program');

  for (const program of [missing, notAProgram]) {
    await assert.rejects(openExternal(program, join(dir, 'a.cbz')), (error: Error) => {
      assert.ok(error.message.startsWith("Couldn't start "), error.message);
      assert.ok(error.message.includes(program), error.message);
      return true;
    });
  }
});

test('says what is wrong, by the kind of failure', () => {
  const program = '/opt/reader/reader';
  assert.match(startFailureText(program, 'ENOENT'), /wasn't found/);
  for (const code of ['EACCES', 'EPERM', 'EINVAL', 'EFTYPE', 'UNKNOWN']) {
    const text = startFailureText(program, code);
    assert.match(text, /isn't a program this app can start/, code);
    assert.doesNotMatch(text, /still there/, code);
  }
  assert.match(startFailureText(program, 'EMFILE'), /EMFILE/);
  assert.match(startFailureText(program, undefined), /^Couldn't start \/opt\/reader\/reader\./);
  for (const code of ['ENOENT', 'EACCES', 'EMFILE', undefined]) {
    assert.ok(startFailureText(program, code).includes(program));
  }
});

test('a file that is not really a program says so, not that it is missing', async (t) => {
  const dir = scratch(t);
  const fake = join(dir, 'fake.exe'); // text inside: Windows refuses it (UNKNOWN), Linux sees no execute bit (EACCES)
  writeFileSync(fake, 'not a program');

  await assert.rejects(openExternal(fake, join(dir, 'a.cbz')), (error: Error) => {
    assert.match(error.message, /isn't a program this app can start/);
    assert.doesNotMatch(error.message, /still there/);
    return true;
  });
});

// The Desktop Reader's .deb installs it here, so it is the reader to use when none has been chosen.
const readerPackage = JSON.parse(readFileSync(new URL('../../desktop_reader/package.json', import.meta.url), 'utf8'));
const installed = `/usr/bin/${readerPackage.build.linux.executableName}`;

test("on Linux the installed Desktop Reader is the default reader program", () => {
  assert.equal(defaultReader('linux', (path) => path === installed), installed);
});

test('there is no default reader on Linux without it, or on Windows', () => {
  assert.equal(defaultReader('linux', () => false), null);
  assert.equal(defaultReader('win32', () => true), null);
});
