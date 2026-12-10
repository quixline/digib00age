import { test } from 'node:test';
import assert from 'node:assert/strict';
import { removeFolderQuietly } from '../src/main/download.ts';

test('a folder that cannot be removed is left, not reported', async () => {
  await assert.doesNotReject(
    removeFolderQuietly('/somewhere/comic-abc', async () => {
      throw new Error('EBUSY: resource busy or locked');
    }),
  );
});

test('a folder is removed with retries, so a reader that lets go late does not block it', async () => {
  const seen: { path: string; options: object }[] = [];
  await removeFolderQuietly('/somewhere/comic-abc', async (path, options) => {
    seen.push({ path: String(path), options: options ?? {} });
  });
  assert.equal(seen.length, 1);
  assert.equal(seen[0].path, '/somewhere/comic-abc');
  assert.deepEqual(seen[0].options, { recursive: true, force: true, maxRetries: 3 });
});
