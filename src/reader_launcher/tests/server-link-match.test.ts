import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseServerAddress } from '../../electron_shared/server.ts';

test('what it accepts is what a link from that server would name', async () => {
  const { parseLink } = await import('../src/shared/link.ts');
  const result = parseServerAddress('Library:9800');
  assert.ok(result.ok);
  if (!result.ok) return;
  const link = parseLink(`digib00age://open?server=${encodeURIComponent('http://library:9800')}&issue=3`);
  assert.ok(link.ok && link.link.server === result.origin);
});
