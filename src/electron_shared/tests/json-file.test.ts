import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { TestContext } from 'node:test';
import { createJsonFile } from '../json-file.ts';

interface Sample {
  name: string;
}
const fromData = (data: Record<string, unknown> | null): Sample => ({
  name: typeof data?.name === 'string' ? data.name : 'default',
});

function fileIn(t: TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), 'db00-json-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return join(dir, 'settings.json');
}

test('gives the defaults when there is no file, and does not call that damaged', (t) => {
  const store = createJsonFile(fileIn(t), fromData);
  assert.deepEqual(store.read(), { name: 'default' });
  assert.equal(store.damaged(), false);
});

test('writes and reads back, creating the folder it needs', (t) => {
  const file = join(fileIn(t), '..', 'new', 'settings.json');
  const store = createJsonFile(file, fromData);
  assert.deepEqual(store.write({ name: 'kept' }), { name: 'kept' });
  assert.deepEqual(createJsonFile(file, fromData).read(), { name: 'kept' });
  assert.equal(existsSync(`${file}.tmp`), false);
});

test('a file that is not an object is set aside, reported, and the defaults used', (t) => {
  for (const content of ['{not json', 'null', '[]', '7']) {
    const file = fileIn(t);
    writeFileSync(file, content);
    const store = createJsonFile(file, fromData);
    assert.deepEqual(store.read(), { name: 'default' }, content);
    assert.equal(store.damaged(), true, content);
    assert.equal(readFileSync(`${file}.damaged`, 'utf8'), content);
    assert.equal(existsSync(file), false);
  }
});

test('values of the wrong type fall back to the defaults without calling the file damaged', (t) => {
  const file = fileIn(t);
  writeFileSync(file, JSON.stringify({ name: 7 }));
  const store = createJsonFile(file, fromData);
  assert.deepEqual(store.read(), { name: 'default' });
  assert.equal(store.damaged(), false);
});

test('a file that cannot be written says so plainly', (t) => {
  const blocker = fileIn(t);
  writeFileSync(blocker, 'x'); // a file where a folder is needed
  const store = createJsonFile(join(blocker, 'settings.json'), fromData);
  assert.throws(() => store.write({ name: 'a' }), /Couldn't save your settings/);
});
