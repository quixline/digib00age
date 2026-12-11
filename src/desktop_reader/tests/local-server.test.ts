// The one look at this PC on first run (v2.12 Item 5): asked once, only with no server chosen, never rejecting.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createLocalServerFinder, LOCAL_ADDRESS } from '../src/main/server/local-server.ts';
import type { ConnectionResult } from '../src/shared/types.ts';

function finder(answer: () => Promise<ConnectionResult>, server: string | null = null) {
  const asked: [string, number][] = [];
  const find = createLocalServerFinder(
    () => server,
    (address, ms) => {
      asked.push([address, ms]);
      return answer();
    },
  );
  return { find, asked };
}

test('a library answering on this PC is offered with its address and tabs', async () => {
  const { find, asked } = finder(async () => ({ ok: true, address: 'http://localhost:9800', tabs: 4 }));
  assert.deepEqual(await find(), { address: 'http://localhost:9800', tabs: 4 });
  // Only localhost on the port digib00age uses, and a short wait.
  assert.equal(asked.length, 1);
  assert.equal(asked[0][0], LOCAL_ADDRESS);
  assert.equal(LOCAL_ADDRESS, 'localhost:9800');
  assert.ok(asked[0][1] <= 2000);
});

test('nothing answering, or something that is not digib00age, gives null; a failure never rejects', async () => {
  assert.equal(await finder(async () => ({ ok: false, message: 'no' })).find(), null);
  assert.equal(await finder(async () => { throw new Error('boom'); }).find(), null);
});

test('it is asked once while the app runs, however many times the window asks', async () => {
  const { find, asked } = finder(async () => ({ ok: true, address: 'http://localhost:9800', tabs: 1 }));
  const [a, b] = await Promise.all([find(), find()]);
  assert.deepEqual(a, b);
  await find();
  assert.equal(asked.length, 1);
  const none = finder(async () => ({ ok: false, message: 'no' }));
  await none.find();
  await none.find();
  assert.equal(none.asked.length, 1);
});

test('with a server already chosen nothing is asked at all', async () => {
  const { find, asked } = finder(async () => ({ ok: true, address: 'http://localhost:9800', tabs: 1 }), 'http://library:9800');
  assert.equal(await find(), null);
  assert.equal(asked.length, 0);
});
